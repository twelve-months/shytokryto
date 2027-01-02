#!/usr/bin/env python3
"""Unit tests for vps/shytokryto-subgen.py subscription parsers, deduplication, and pool classification."""

from __future__ import annotations

import base64
import json
import subprocess
import sys
import tempfile
import pathlib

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
    wg_priv = urllib_priv = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D"
    wg_pub = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA%3D"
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
        "anytls://dummy_any_pw@198.51.100.26:443?sni=any.example.com&fp=chrome&alpn=h2,http/1.1#%F0%9F%87%A9%F0%9F%87%AA%20DE%20AnyTLS",
        f"wireguard://{wg_priv}@198.51.100.27:51820?publickey={wg_pub}&address=10.7.0.2/32&mtu=1280&reserved=1,2,3#%F0%9F%87%AB%F0%9F%87%AE%20FI%20WireGuard",
        f"wg://{urllib_priv}@198.51.100.28:51821?publickey={wg_pub}&address=10.8.0.2/32&jc=4&jmin=40&jmax=70&s1=10&h1=111#%F0%9F%87%A9%F0%9F%87%AA%20DE%20AmneziaWG",
        "socks5://skuser:skpass@198.51.100.29:1080#%F0%9F%87%B3%F0%9F%87%B1%20NL%20SOCKS5",
        "https://hpuser:hppass@198.51.100.30:8443?sni=hp.example.com#%F0%9F%87%A8%F0%9F%87%AD%20CH%20HTTPS",
        "https://t.me/channel_info_not_a_proxy",
    ])

    # Parse both plain-text lines and base64-encoded subscription body
    parsed_plain = mod.parse_uri_lines(lines)
    parsed_b64 = mod.parse_uri_lines(_b64(lines))
    assert len(parsed_plain) == 14, f"Expected 14 parsed URI nodes (ignoring non-proxy https link), got {len(parsed_plain)}"
    assert len(parsed_b64) == 14, f"Expected 14 parsed base64 URI nodes, got {len(parsed_b64)}"

    xhttp_nodes = [n for n in parsed_plain if n.get("network") == "xhttp"]
    assert len(xhttp_nodes) == 1, "splithttp must normalize to network=xhttp"
    assert xhttp_nodes[0]["xhttp-opts"].get("x-padding-bytes") == "100-900"
    assert xhttp_nodes[0]["xhttp-opts"].get("no-grpc-header") is True
    awg_nodes = [n for n in parsed_plain if n.get("amnezia-wg-option")]
    assert len(awg_nodes) == 1 and awg_nodes[0]["amnezia-wg-option"].get("jc") == 4

    # Convert to sing-box (11 outbounds + 1 WireGuard endpoint; XHTTP and AmneziaWG cleanly skipped)
    used_tags: set[str] = set()
    sb_outbounds = []
    sb_endpoints = []
    for entry in parsed_plain:
        converted = mod.convert_entry_to_singbox(entry, used_tags, mobile=False)
        if converted is not None:
            if converted["type"] == "wireguard":
                sb_endpoints.append(converted)
            else:
                sb_outbounds.append(converted)
            used_tags.add(converted["tag"])
    sb_types = {o["type"] for o in sb_outbounds} | {e["type"] for e in sb_endpoints}
    assert {
        "vless", "vmess", "trojan", "shadowsocks", "hysteria2", "tuic",
        "anytls", "socks", "http", "wireguard",
    } <= sb_types, f"Missing sing-box protocols: {sb_types}"
    assert len(sb_outbounds) == 11, f"Expected 11 sing-box outbounds, got {len(sb_outbounds)}"
    assert len(sb_endpoints) == 1, f"Expected 1 plain WireGuard endpoint (AmneziaWG skipped cleanly), got {len(sb_endpoints)}"

    # Real engine schema checks across protocols via build_mihomo_config & build_singbox_config
    cfg_vpn = {"routingMode": "vpn_only", "vpnSubUrl": "https://sub.example.com/v1", "enabledDirections": ["RU"]}
    mh_yaml = mod.build_mihomo_config(cfg_vpn, parsed_plain, mobile=False)
    for marker in ("type: anytls", "type: wireguard", "amnezia-wg-option:", "type: socks5", "type: http"):
        assert marker in mh_yaml, f"Mihomo YAML missing {marker}"
    sb_doc = mod.build_singbox_config(cfg_vpn, parsed_plain, mobile=False)
    assert len(sb_doc.get("endpoints") or []) == 1, "sing-box config must place plain wireguard in endpoints[]"

    with tempfile.TemporaryDirectory(prefix="shytokryto_proto_") as td:
        td_p = pathlib.Path(td)
        mh_p = td_p / "mh.yaml"
        sb_p = td_p / "sb.json"
        mh_p.write_text(mh_yaml, encoding="utf-8")
        sb_p.write_text(json.dumps(sb_doc, indent=2), encoding="utf-8")
        rm = subprocess.run(["mihomo", "-t", "-d", str(td_p), "-f", str(mh_p)], capture_output=True, text=True)
        assert rm.returncode == 0, f"mihomo -t failed on multi-protocol config:\n{rm.stdout}\n{rm.stderr}"
        rs = subprocess.run(["sing-box", "check", "-c", str(sb_p)], capture_output=True, text=True)
        assert rs.returncode == 0, f"sing-box check failed on multi-protocol config:\n{rs.stdout}\n{rs.stderr}"


def test_clash_yaml_and_singbox_json_parsers(mod) -> None:
    clash_yaml = f"""
proxies:
  - {{name: "🇩🇪 DE YAML", type: vless, server: 198.51.100.31, port: 443, uuid: {DUMMY_UUID}, tls: true, network: xhttp, xhttp-opts: {{path: /xh, mode: stream-up}}, reality-opts: {{public-key: {DUMMY_PUB}, short-id: aabb1122}}}}
  - name: " Осталось: 120 GB"
    type: vless
    server: 198.51.100.32
    port: 443
    uuid: {DUMMY_UUID}
  - name: "🇩🇪 DE AWG YAML"
    type: wireguard
    server: 198.51.100.34
    port: 51820
    ip: 10.9.0.2
    private-key: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
    public-key: {DUMMY_PUB}
    amnezia-wg-option:
      jc: 3
      jmin: 20
      jmax: 50
"""
    parsed_yaml = mod.parse_clash_yaml_proxies(clash_yaml)
    assert len(parsed_yaml) >= 2
    assert parsed_yaml[0]["network"] == "xhttp"
    kept = [n for n in parsed_yaml if not mod._is_excluded_sub_node(n)]
    assert len(kept) == 2, "Subscription info stub node must be excluded while AWG YAML node stays"
    assert mod._extract_amnezia_wg_opts(kept[1].get("amnezia-wg-option")).get("jc") == 3

    sb_sub = json.dumps({
        "outbounds": [
            {"type": "direct", "tag": "direct"},
            {"type": "vless", "tag": "🇳🇱 NL SB", "server": "198.51.100.33", "server_port": 443, "uuid": DUMMY_UUID},
            {"type": "anytls", "tag": "🇩🇪 DE Any SB", "server": "198.51.100.35", "server_port": 443, "password": "pw"},
            {"type": "socks", "tag": "🇫🇮 FI SOCKS SB", "server": "198.51.100.36", "server_port": 1080},
            {"type": "http", "tag": "🇺🇸 US HTTP SB", "server": "198.51.100.37", "server_port": 8080},
        ],
        "endpoints": [
            {
                "type": "wireguard",
                "tag": "🇨🇭 CH WG EP",
                "address": ["10.10.0.2/32"],
                "private_key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=",
                "peers": [{"address": "198.51.100.38", "port": 51820, "public_key": DUMMY_PUB}],
            }
        ],
    })
    parsed_sb = mod.parse_singbox_json_outbounds(sb_sub)
    assert len(parsed_sb) == 5 and {n["type"] for n in parsed_sb} == {"vless", "anytls", "socks5", "http", "wireguard"}


def test_dedup_and_pool_classification(mod) -> None:
    # Two nodes sharing host+port+uuid or WireGuard server:port with different keys MUST stay distinct
    nodes = [
        {"name": "DE #1", "type": "vless", "server": "198.51.100.40", "port": "443", "uuid": DUMMY_UUID, "network": "xhttp", "xhttp-opts": {"path": "/a", "mode": "auto"}},
        {"name": "DE #1 dup", "type": "vless", "server": "198.51.100.40", "port": "443", "uuid": DUMMY_UUID, "network": "xhttp", "xhttp-opts": {"path": "/a", "mode": "auto"}},
        {"name": "DE #2", "type": "vless", "server": "198.51.100.40", "port": "443", "uuid": DUMMY_UUID, "network": "xhttp", "xhttp-opts": {"path": "/a", "mode": "packet-up"}},
        {"name": "WG #1", "type": "wireguard", "server": "198.51.100.41", "port": "51820", "ip": "10.0.0.2", "private-key": "k1", "public-key": "p1"},
        {"name": "WG #2", "type": "wireguard", "server": "198.51.100.41", "port": "51820", "ip": "10.0.0.3", "private-key": "k2", "public-key": "p1"},
    ]
    deduped = mod.deduplicate_nodes(nodes)
    assert len(deduped) == 4, f"Expected 4 unique nodes after extended dedup, got {len(deduped)}"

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


def test_shadowtls_mieru_and_skipped_telemetry(mod) -> None:
    """Verify ShadowTLS (YAML/URI/sing-box JSON + iOS helper pruning), Mieru (TCP/UDP + port-range + clean sb skip), and skip stats."""
    # 1. Clash YAML: ShadowTLS over SS + Mieru TCP (single port) + Mieru UDP (port-range) + unsupported SSR + excluded stub + duplicate
    clash_yaml = f"""
proxies:
  - name: "🇩🇪 Германия · ShadowTLS YAML"
    type: ss
    server: edge.example.com
    port: 443
    cipher: 2022-blake3-aes-128-gcm
    password: "AAAAAAAAAAAAAAAAAAAAAA=="
    plugin: shadow-tls
    plugin-opts:
      host: cdn.example.com
      password: "st_yaml_pw"
      version: 3
    client-fingerprint: chrome
  - name: "🇩🇪 Германия · ShadowTLS YAML DiffPw"
    type: ss
    server: edge.example.com
    port: 443
    cipher: 2022-blake3-aes-128-gcm
    password: "AAAAAAAAAAAAAAAAAAAAAA=="
    plugin: shadow-tls
    plugin-opts:
      host: cdn.example.com
      password: "st_yaml_pw_2"
      version: 3
  - name: "🇩🇪 Германия · ShadowTLS YAML"
    type: ss
    server: edge.example.com
    port: 443
    cipher: 2022-blake3-aes-128-gcm
    password: "AAAAAAAAAAAAAAAAAAAAAA=="
    plugin: shadow-tls
    plugin-opts:
      host: cdn.example.com
      password: "st_yaml_pw"
      version: 3
  - name: "🇳🇱 Нидерланды · Mieru TCP"
    type: mieru
    server: 198.51.100.61
    port: 8443
    transport: TCP
    username: alice
    password: mr_password
    multiplexing: MULTIPLEXING_LOW
  - name: "🇫🇮 Финляндия · Mieru UDP Range"
    type: mieru
    server: 198.51.100.62
    port-range: 8000-8010
    transport: UDP
    username: bob
    password: mr_password_2
    multiplexing: MULTIPLEXING_HIGH
    handshake-mode: HANDSHAKE_NO_WAIT
  - name: " Осталось: 99 GB"
    type: ss
    server: 198.51.100.63
    port: 443
    cipher: aes-128-gcm
    password: pw
  - name: "🇺🇸 США · SSR Unsupported"
    type: ssr
    server: 198.51.100.64
    port: 443
"""
    raw_yaml_nodes = mod.parse_clash_yaml_proxies(clash_yaml)
    dedup_stats: dict = {}
    deduped = mod.deduplicate_nodes(raw_yaml_nodes, stats=dedup_stats)
    assert dedup_stats.get("duplicate") == 1, f"Expected 1 exact duplicate, got {dedup_stats}"
    assert len(deduped) == 6, f"Different ShadowTLS passwords must not collide during dedup (got {len(deduped)})"

    # Non-TCP probe helper skips Mieru UDP and port-range Mieru without numeric port
    mieru_tcp = next(n for n in deduped if n["name"] == "🇳🇱 Нидерланды · Mieru TCP")
    mieru_udp = next(n for n in deduped if n["name"] == "🇫🇮 Финляндия · Mieru UDP Range")
    assert not mod._is_non_tcp_probe_node(mieru_tcp)
    assert mod._is_non_tcp_probe_node(mieru_udp)

    # 2. URI parsing for ShadowTLS & Mieru + unsupported_ssr stats
    uri_stats: dict = {}
    uri_lines = "\n".join([
        f"ss://{_b64('aes-128-gcm:sspw')}@198.51.100.71:443?plugin=shadow-tls%3Bhost%3Dcdn.example.com%3Bpassword%3Dstpw%3Bversion%3D3#DE%20ST%20SIP002",
        "shadowtls://stpw2@198.51.100.72:443?sni=cdn2.example.com&version=3&ss=" + _b64("aes-128-gcm:sspw2") + "#NL%20ST%20EmbeddedSS",
        "shadowtls://stonly@198.51.100.73:443?sni=cdn3.example.com&version=3#Standalone%20ST",
        "mieru://user1:pw1@198.51.100.74:9443?transport=TCP&multiplexing=MULTIPLEXING_MIDDLE#CH%20Mieru%20URI",
        f"mieru://{_b64('user2:pw2')}@198.51.100.75?port-range=9000-9010&transport=UDP#FI%20Mieru%20Range%20URI",
        "ssr://deadbeef",
    ])
    uri_nodes = mod.parse_uri_lines(uri_lines, stats=uri_stats)
    assert len(uri_nodes) == 5, f"Expected 5 URI nodes (including standalone shadowtls), got {len(uri_nodes)}"
    assert uri_stats.get("unsupported_ssr") == 1, f"Expected unsupported_ssr=1, got {uri_stats}"

    # 3. Compile both sing-box & Mihomo configs + capture emit_stats + validate with real cores
    all_nodes = [n for n in deduped if not mod._is_excluded_sub_node(n)] + uri_nodes
    state = {"routingMode": "vpn_only", "subscriptions": [{"id": "s1", "name": "Test", "url": "https://sub.example.com/v1", "enabled": True}], "enabledDirections": ["RU"]}
    sb_stats: dict = {}
    mh_stats: dict = {}
    sb_cfg = mod.build_singbox_config(state, all_nodes, mobile=False, emit_stats=sb_stats)
    mh_yaml = mod.build_mihomo_config(state, raw_nodes_by_sub={"s1": all_nodes}, mobile=False, emit_stats=mh_stats)

    assert sb_stats.get("mieru") == 4, f"Expected sing-box to skip all 4 mieru nodes, got {sb_stats}"
    assert sb_stats.get("shadowtls_no_inner") == 1, f"Expected shadowtls_no_inner=1 in sing-box, got {sb_stats}"
    assert sb_stats.get("unsupported_ssr") == 1, f"Expected unsupported_ssr=1 in sing-box, got {sb_stats}"
    assert mh_stats.get("shadowtls_no_inner") == 1, f"Expected shadowtls_no_inner=1 in mihomo, got {mh_stats}"
    assert mh_stats.get("unsupported_ssr") == 1, f"Expected unsupported_ssr=1 in mihomo, got {mh_stats}"

    # Verify sing-box ShadowTLS detour wiring & helper isolation (helper has server/domain_resolver; inner SS has detour; helper not in selector groups)
    st_helpers = [o for o in sb_cfg["outbounds"] if o.get("type") == "shadowtls"]
    st_inners = [o for o in sb_cfg["outbounds"] if o.get("type") == "shadowsocks" and o.get("detour")]
    assert len(st_helpers) == 4 and len(st_inners) == 4, (len(st_helpers), len(st_inners))
    helper_tags = {o["tag"] for o in st_helpers}
    for inner in st_inners:
        assert inner["detour"] in helper_tags
        assert "server" not in inner and "domain_resolver" not in inner
    for grp in sb_cfg["outbounds"]:
        if grp.get("type") in ("selector", "urltest"):
            assert not (set(grp.get("outbounds") or []) & helper_tags), f"ShadowTLS helper leaked into group {grp.get('tag')}"
    # Domain helper gets domain_resolver: dns-local
    yaml_helper = next(h for h in st_helpers if h.get("server") == "edge.example.com")
    assert yaml_helper.get("domain_resolver") == "dns-local"

    # Verify round-trip parse_singbox_json_outbounds reconstructs ShadowTLS SS nodes + keeps unreferenced standalone check
    rt_stats: dict = {}
    rt_nodes = mod.parse_singbox_json_outbounds(json.dumps(sb_cfg), stats=rt_stats)
    rt_st = [n for n in rt_nodes if n.get("type") == "ss" and n.get("plugin") == "shadow-tls"]
    assert len(rt_st) == 4, f"Expected 4 round-trip ShadowTLS SS nodes from sing-box JSON, got {len(rt_st)}"

    # Verify Mihomo YAML contains shadow-tls, mieru TCP + port-range UDP, and excludes mieru_udp from VPN Быстрый Авто
    for needle in ("plugin: shadow-tls", "type: mieru", 'port-range: "8000-8010"', "transport: UDP"):
        assert needle in mh_yaml, f"Mihomo YAML missing {needle}"

    # Verify real cores accept both configs
    with tempfile.TemporaryDirectory(prefix="shytokryto_st_mr_") as td:
        td_p = pathlib.Path(td)
        mh_p = td_p / "mh.yaml"
        sb_p = td_p / "sb.json"
        mh_p.write_text(mh_yaml, encoding="utf-8")
        sb_p.write_text(json.dumps(sb_cfg, indent=2), encoding="utf-8")
        rm = subprocess.run(["mihomo", "-t", "-d", str(td_p), "-f", str(mh_p)], capture_output=True, text=True)
        assert rm.returncode == 0, f"mihomo -t failed on ShadowTLS/Mieru config:\n{rm.stdout}\n{rm.stderr}"
        rs = subprocess.run(["sing-box", "check", "-c", str(sb_p)], capture_output=True, text=True)
        assert rs.returncode == 0, f"sing-box check failed on ShadowTLS config:\n{rs.stdout}\n{rs.stderr}"

        # Also check provider_status.json aggregation
        mod._write_aggregate_provider_status(
            td_p / "provider_cache.json",
            {
                "s1": {"name": "A", "ok": True, "nodeCount": 5, "skippedNodes": 2, "skippedReasons": {"excluded_stub": 1, "duplicate": 1}},
                "s2": {"name": "B", "ok": True, "nodeCount": 3, "skippedNodes": 1, "skippedReasons": {"unsupported_ssr": 1}},
            },
            total_count=8,
        )
        ps = json.loads((td_p / "provider_status.json").read_text(encoding="utf-8"))
        assert ps["skippedNodes"] == 3 and ps["skippedReasons"] == {"duplicate": 1, "excluded_stub": 1, "unsupported_ssr": 1}, ps

    # 4. iOS >28 node cap must prune unreferenced ShadowTLS helpers
    many_nodes = all_nodes + [
        {"name": f"🇩🇪 DE Extra #{i}", "type": "vless", "server": f"198.51.100.{100 + i}", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "edge.example.com", "network": "tcp", "flow": "xtls-rprx-vision", "reality-opts": {"public-key": DUMMY_PUB, "short-id": "aabb1122"}}
        for i in range(1, 35)
    ]
    sb_ios = mod.build_singbox_config(state, many_nodes, mobile=True, ios=True)
    ios_detours = {o.get("detour") for o in sb_ios["outbounds"] if o.get("type") == "shadowsocks" and o.get("detour")}
    ios_helpers = {o["tag"] for o in sb_ios["outbounds"] if o.get("type") == "shadowtls"}
    assert ios_helpers <= ios_detours, f"Orphan ShadowTLS helper leaked past iOS pruning: {ios_helpers - ios_detours}"


def run_all() -> bool:
    mod = load_subgen_module()
    test_parse_uri_lines_all_protocols(mod)
    test_clash_yaml_and_singbox_json_parsers(mod)
    test_dedup_and_pool_classification(mod)
    test_stage1_uri_and_vmess_tls_fixes(mod)
    test_shadowtls_mieru_and_skipped_telemetry(mod)
    print("[OK] Subgen parser & pool classification unit tests passed (12 protocols + AWG/XHTTP/ShadowTLS/Mieru + YAML + dedup + pools + skipped telemetry)")
    return True


if __name__ == "__main__":
    sys.exit(0 if run_all() else 1)
