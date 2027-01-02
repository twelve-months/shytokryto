#!/usr/bin/env python3
"""Subgen routing, sing-box check, and mihomo -t regression gates (3b, B2, B4..B24)."""

from __future__ import annotations

import concurrent.futures
import ipaddress
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import urllib.parse

from _helpers import (
    DUMMY_HY2,
    DUMMY_PUB,
    DUMMY_UUID,
    DUMMY_VPS_IP,
    SUBGEN_SRC,
    dns_rule_iter_leaf,
    find_mihomo,
    find_singbox,
    get_mh_direct_nameserver,
    load_subgen_module,
    parse_mh_nameserver_policy,
    read_all_swift_text,
    run_mihomo_check,
    run_singbox_check,
)


def _base_state() -> dict:
    return {
        "schemaVersion": 2,
        "routingMode": "dual",
        "serverIp": "203.0.113.10",
        "visionPort": 443,
        "serverName": "edge.example.com",
        "uuid": DUMMY_UUID,
        "publicKey": DUMMY_PUB,
        "shortId": "a1b2c3d4",
        "vpsCountryCode": "DE",
        "enabledDirections": ["RU"],
        "forbidDirectByDirection": {"RU": True},
        "subscriptions": [
            {"id": "SUBA", "name": "SubA", "url": "https://sub-a.example.com/api", "enabled": True},
            {"id": "SUBB", "name": "SubB", "url": "https://sub-b.example.com/api", "enabled": True},
        ],
    }


def gate_3b_mobile_desktop_naming(mod, all_swift: str) -> bool:
    """Gate 3b: Mobile <-> Desktop naming, simultaneous directions & top-category ordering."""
    ok = True
    dummy_state = {
        "routingMode": "dual",
        "serverIp": "198.51.100.10",
        "visionPort": "443",
        "serverName": "example.com",
        "vpsCountryCode": "AZ",
        "enabledDirections": ["RU", "AZ"],
        "forbidDirectByDirection": {"RU": False, "BY": True, "AZ": True},
        "uuid": "00000000-0000-0000-0000-000000000001",
        "publicKey": "cHVibGljS2V5RXhhbXBsZTAwMDAwMDAwMDAwMDAwMDA",
        "shortId": "01020304",
        "hy2Password": "dummy_hy2_pass",
        "vpnSubUrl": "https://sub.example.com/v1/test",
        "rules": [{"matchType": "DOMAIN-SUFFIX", "value": "example.az", "target": "🇦🇿 АЗ"}],
    }
    dummy_nodes = [
        {"name": "🇩🇪 Германия, Франкфурт", "type": "vless", "server": "198.51.100.20", "port": "443", "uuid": "00000000-0000-0000-0000-000000000002", "tls": "true", "servername": "de.example.com"},
        {"name": "🇷🇺 Россия, Москва", "type": "vless", "server": "198.51.100.21", "port": "443", "uuid": "00000000-0000-0000-0000-000000000003", "tls": "true", "servername": "ru.example.com"},
        {"name": "🇧🇾 Беларусь, Минск", "type": "vless", "server": "198.51.100.22", "port": "443", "uuid": "00000000-0000-0000-0000-000000000004", "tls": "true", "servername": "by.example.com"},
        {"name": "🇺🇸 Соединенные Штаты Америки, Нью-Йорк", "type": "vless", "server": "198.51.100.23", "port": "443", "uuid": "00000000-0000-0000-0000-000000000005", "tls": "true", "servername": "us.example.com"},
    ]
    mob_cfg = mod.build_singbox_config(dummy_state, dummy_nodes, mobile=True)
    desk_cfg = mod.build_singbox_config(dummy_state, dummy_nodes, mobile=False)
    by_state = dict(dummy_state, enabledDirections=["BY", "AZ"], forbidDirectByDirection={"BY": False, "AZ": True})
    mob_by_cfg = mod.build_singbox_config(by_state, dummy_nodes, mobile=True)
    desk_by_cfg = mod.build_singbox_config(by_state, dummy_nodes, mobile=False)
    multi_state = dict(dummy_state, vpsCountryCode="DE", enabledDirections=["RU", "BY", "AZ"], forbidDirectByDirection={"RU": True, "BY": True, "AZ": True})
    mob_multi_cfg = mod.build_singbox_config(multi_state, dummy_nodes, mobile=True)
    desk_multi_cfg = mod.build_singbox_config(multi_state, dummy_nodes, mobile=False)
    none_state = dict(dummy_state, enabledDirections=[], forbidDirectByDirection={})
    mob_none_cfg = mod.build_singbox_config(none_state, dummy_nodes, mobile=True)
    desk_none_cfg = mod.build_singbox_config(none_state, dummy_nodes, mobile=False)
    degraded_vpn_state = {"routingMode": "vpn_only", "vpnSubUrl": "https://sub.example.com/v1/test", "enabledDirections": []}
    degraded_vpn_cfg = mod.build_singbox_config(degraded_vpn_state, [], mobile=False)

    mob_tags = [o["tag"] for o in mob_cfg["outbounds"]]
    mob_by_tags = [o["tag"] for o in mob_by_cfg["outbounds"]]
    mob_multi_tags = [o["tag"] for o in mob_multi_cfg["outbounds"]]
    mob_none_tags = [o["tag"] for o in mob_none_cfg["outbounds"]]
    expected_top7 = ["Весь мир", "Россия", "Азербайджан", "Игры", "Push", "Торренты", "Другие правила"]
    expected_by_top7 = ["Весь мир", "Беларусь", "Азербайджан", "Игры", "Push", "Торренты", "Другие правила"]
    expected_none_top5 = ["Весь мир", "Игры", "Push", "Торренты", "Другие правила"]
    expected_presets = [
        "VPN Авто → VPS AZ · Vision",
        "VPN Ручной → VPS AZ · Vision",
        "VPS AZ · Vision",
        "VPS AZ · Hysteria2",
        "Звонки Авто",
        "VPN Россия",
    ]
    desk_tun = next((ib for ib in (desk_cfg.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
    if mob_tags[:7] != expected_top7 or any(t in mob_tags for t in ("Звонки", "📞 Звонки")):
        print(f"[FAIL] Mobile top-7 categories mismatch: got {mob_tags[:8]}, expected {expected_top7}", file=sys.stderr)
        ok = False
    elif desk_tun.get("stack") != "mixed":
        print(f"[FAIL] Regression gate 3b: desktop sing-box TUN must stay stack=mixed (got {desk_tun.get('stack')})", file=sys.stderr)
        ok = False
    elif "VPN Авто · AZ" in mob_tags:
        print("[FAIL] Mobile sing-box must omit dead desktop-only 'VPN Авто · AZ' selector", file=sys.stderr)
        ok = False
    elif mob_by_tags[:7] != expected_by_top7 or "VPN Беларусь" not in mob_by_tags:
        print(f"[FAIL] Mobile BY secondary categories mismatch: got {mob_by_tags[:7]}", file=sys.stderr)
        ok = False
    elif "Россия" not in mob_multi_tags or "Беларусь" not in mob_multi_tags or "Азербайджан" not in mob_multi_tags or "Звонки Авто" not in mob_multi_tags or "VPS DE · Vision" not in mob_multi_tags:
        print(f"[FAIL] Multi-direction RU+BY+AZ missing categories or DE VPS preset: {mob_multi_tags[:8]}", file=sys.stderr)
        ok = False
    elif mob_none_tags[:5] != expected_none_top5 or "Россия" in mob_none_tags or "Азербайджан" in mob_none_tags or "VPN Россия" in mob_none_tags:
        print(f"[FAIL] Mobile NONE secondary categories mismatch: got {mob_none_tags[:6]}", file=sys.stderr)
        ok = False
    elif not any(r.get("action") == "reject" for r in degraded_vpn_cfg.get("route", {}).get("rules", [])):
        print("[FAIL] Degraded vpn_only (0 nodes) missing zero-leak reject guard!", file=sys.stderr)
        ok = False
    elif any(p not in mob_tags for p in expected_presets) or "🇩🇪 Германия · Франкфурт" not in mob_tags or "🇺🇸 США · Нью-Йорк" not in mob_tags:
        print("[FAIL] Mobile preset dot-separated / США naming drifted from desktop!", file=sys.stderr)
        ok = False
    elif any(req not in all_swift for req in ("Весь мир", "Другие правила", "· Hysteria2", "VPS")):
        print("[FAIL] Swift localizedGroupName drifted from subgen mobile_display_tag_map!", file=sys.stderr)
        ok = False
    else:
        sb_bin = find_singbox()
        if sb_bin:
            def _chk_sb_3b(item):
                label, cfg_obj = item
                rc, rerr = run_singbox_check(cfg_obj, sb_bin)
                return label, rc, rerr

            sb_items = [
                ("desktop-ru", desk_cfg),
                ("mobile-ru", mob_cfg),
                ("desktop-by", desk_by_cfg),
                ("mobile-by", mob_by_cfg),
                ("desktop-multi", desk_multi_cfg),
                ("mobile-multi", mob_multi_cfg),
                ("desktop-none", desk_none_cfg),
                ("mobile-none", mob_none_cfg),
                ("degraded-vpn-only", degraded_vpn_cfg),
            ]
            with concurrent.futures.ThreadPoolExecutor(max_workers=min(6, len(sb_items))) as pool:
                for label, rcode, rerr in pool.map(_chk_sb_3b, sb_items):
                    if rcode != 0:
                        print(f"[FAIL] sing-box check ({label}):\n{rerr}", file=sys.stderr)
                        ok = False
    if ok:
        print("[OK] Mobile & desktop sing-box naming, multi-directions (RU/BY/AZ), США, and schema verified")
    return ok


def gate_b2_vpn_only_and_fallback() -> bool:
    """B2: vpn_only zero-VPS-leak + B2b: sniFallbackEnabled validation."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    with tempfile.TemporaryDirectory(prefix="shytokryto_b2_") as reg_dir_str:
        reg_sup = pathlib.Path(reg_dir_str) / "support"
        reg_sup.mkdir(parents=True, exist_ok=True)
        reg_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=reg_dir_str)
        dummy_sni = "vpn-only-secret.example.com"
        vpn_only_cfg = reg_sup / "vpn_only_state.json"
        vpn_only_cfg.write_text(
            json.dumps({
                "schemaVersion": 2,
                "routingMode": "vpn_only",
                "serverIp": DUMMY_VPS_IP,
                "serverName": dummy_sni,
                "savedCustomSniDomain": "edge-secret-sni.example.com",
                "selfSniEnabled": False,
                "foreignSniDomain": "www.microsoft.com",
                "sniFallbackEnabled": True,
                "sniFallbackDomain": "dl.google.com",
                "fallbackVisionPort": 8444,
                "uuid": DUMMY_UUID,
                "publicKey": DUMMY_PUB,
                "shortId": "a1b2c3d4",
                "hy2Password": DUMMY_HY2,
                "vpsCountryCode": "DE",
                "enabledDirections": ["RU"],
                "forbidDirectByDirection": {"RU": True},
                "vpnSubUrl": "https://sub.example.com/test",
            }, indent=2),
            encoding="utf-8",
        )
        (reg_sup / "provider_cache.json").write_text(
            json.dumps([{
                "name": "🇩🇪 Германия · Тест",
                "type": "vless",
                "server": "203.0.113.55",
                "port": 443,
                "uuid": "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee",
                "tls": True,
                "servername": "node.example.com",
            }]),
            encoding="utf-8",
        )
        sb_vo = reg_sup / "vpn_only_sb.json"
        mh_vo = reg_sup / "vpn_only_mh.yaml"
        sr_vo = subprocess.run(
            [
                sys.executable, str(SUBGEN_SRC),
                "--config", str(vpn_only_cfg),
                "--out", str(sb_vo),
                "--out-mihomo", str(mh_vo),
                "--offline-cache",
                "--secret", "test_bearer_secret",
            ],
            env=reg_env, capture_output=True, text=True, timeout=60,
        )
        if sr_vo.returncode != 0 or not sb_vo.exists() or not mh_vo.exists():
            print(f"[FAIL] Regression gate B2: vpn_only subgen failed:\n{sr_vo.stdout}{sr_vo.stderr}", file=sys.stderr)
            ok = False
        else:
            sb_txt = sb_vo.read_text(encoding="utf-8")
            mh_txt = mh_vo.read_text(encoding="utf-8")
            for secret_val in (
                DUMMY_VPS_IP, DUMMY_UUID, DUMMY_PUB, DUMMY_HY2, dummy_sni,
                "edge-secret-sni.example.com", "dl.google.com", "www.microsoft.com", "8444",
            ):
                if secret_val in sb_txt or secret_val in mh_txt:
                    print(f"[FAIL] Regression gate B2: vpn_only leaked VPS parameter '{secret_val}'!", file=sys.stderr)
                    ok = False
            sb_vo_obj = json.loads(sb_txt)
            tg_vo_rule = next(
                (r for r in (sb_vo_obj.get("route") or {}).get("rules", []) if isinstance(r, dict) and r.get("outbound") and "91.105.192.0/23" in (r.get("ip_cidr") or []) and not r.get("invert")),
                None,
            )
            if not tg_vo_rule or tg_vo_rule.get("outbound") != "VPN Авто":
                print(f"[FAIL] Regression gate B10: vpn_only VoIP rule must target VPN Авто directly (got {tg_vo_rule})", file=sys.stderr)
                ok = False
            if sb_bin:
                r_sb = subprocess.run([sb_bin, "check", "-c", str(sb_vo)], capture_output=True, text=True, timeout=30)
                if r_sb.returncode != 0:
                    print(f"[FAIL] Regression gate B2: sing-box check vpn_only failed:\n{r_sb.stderr}", file=sys.stderr)
                    ok = False
            if mh_bin:
                r_mh = subprocess.run([mh_bin, "-t", "-d", str(reg_sup), "-f", str(mh_vo)], capture_output=True, text=True, timeout=30)
                if r_mh.returncode != 0:
                    print(f"[FAIL] Regression gate B2: mihomo -t vpn_only failed:\n{r_mh.stdout}{r_mh.stderr}", file=sys.stderr)
                    ok = False

        # B2b
        sni_fb_cfg = reg_sup / "sni_fallback_state.json"
        sni_fb_cfg.write_text(
            json.dumps({
                "schemaVersion": 2,
                "routingMode": "vps_only",
                "serverIp": "203.0.113.10",
                "selfSniEnabled": False,
                "foreignSniDomain": "www.microsoft.com",
                "sniFallbackEnabled": True,
                "sniFallbackDomain": "dl.google.com",
                "fallbackVisionPort": 8444,
                "uuid": DUMMY_UUID,
                "publicKey": DUMMY_PUB,
                "shortId": "a1b2c3d4",
                "vpsCountryCode": "DE",
                "enabledDirections": ["RU"],
                "forbidDirectByDirection": {"RU": True},
            }, indent=2),
            encoding="utf-8",
        )
        sb_fb = reg_sup / "sni_fallback_sb.json"
        mh_fb = reg_sup / "sni_fallback_mh.yaml"
        sr_fb = subprocess.run(
            [
                sys.executable, str(SUBGEN_SRC),
                "--config", str(sni_fb_cfg),
                "--out", str(sb_fb),
                "--out-mihomo", str(mh_fb),
                "--offline-cache",
                "--secret", "test_bearer_secret",
            ],
            env=reg_env, capture_output=True, text=True, timeout=60,
        )
        if sr_fb.returncode != 0 or not sb_fb.exists() or not mh_fb.exists():
            print(f"[FAIL] Regression gate B2b: sniFallbackEnabled subgen failed:\n{sr_fb.stdout}{sr_fb.stderr}", file=sys.stderr)
            ok = False
        else:
            sb_fb_txt = sb_fb.read_text(encoding="utf-8")
            mh_fb_txt = mh_fb.read_text(encoding="utf-8")
            for needle in ("VPS (Fallback SNI)", "www.microsoft.com", "dl.google.com", "8444"):
                if needle not in sb_fb_txt or needle not in mh_fb_txt:
                    print(f"[FAIL] Regression gate B2b: missing fallback/foreign SNI token '{needle}' in generated configs", file=sys.stderr)
                    ok = False
            if sb_bin:
                r_sb_fb = subprocess.run([sb_bin, "check", "-c", str(sb_fb)], capture_output=True, text=True, timeout=30)
                if r_sb_fb.returncode != 0:
                    print(f"[FAIL] Regression gate B2b: sing-box check sniFallbackEnabled failed:\n{r_sb_fb.stderr}", file=sys.stderr)
                    ok = False
            if mh_bin:
                r_mh_fb = subprocess.run([mh_bin, "-t", "-d", str(reg_sup), "-f", str(mh_fb)], capture_output=True, text=True, timeout=30)
                if r_mh_fb.returncode != 0:
                    print(f"[FAIL] Regression gate B2b: mihomo -t sniFallbackEnabled failed:\n{r_mh_fb.stdout}{r_mh_fb.stderr}", file=sys.stderr)
                    ok = False
    return ok


def gate_b4_b16_mobile_and_xray(mod) -> bool:
    """B4, B9a, B10a, B10c, B11, B15, B16, B16b, B16c mobile & Xray JSON gates."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()

    try:
        with tempfile.TemporaryDirectory(prefix="shytokryto_b4_") as reg_dir_str:
            reg_sup = pathlib.Path(reg_dir_str) / "support"
            reg_sup.mkdir(parents=True, exist_ok=True)
            reg_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=reg_dir_str)

            (reg_sup / "provider_cache_SUBA.json").write_text(
                json.dumps([{
                    "name": "🇩🇪 Франкфурт",
                    "type": "vless",
                    "server": "198.51.100.11",
                    "port": 443,
                    "uuid": "00000000-0000-4000-8000-0000000000aa",
                    "tls": True,
                    "servername": "edge-a.example.com",
                    "network": "tcp",
                    "flow": "xtls-rprx-vision",
                    "client-fingerprint": "chrome",
                }]),
                encoding="utf-8",
            )
            (reg_sup / "provider_cache_SUBB.json").write_text(
                json.dumps([{
                    "name": "🇳🇱 Амстердам",
                    "type": "vless",
                    "server": "198.51.100.22",
                    "port": 443,
                    "uuid": "00000000-0000-4000-8000-0000000000bb",
                    "tls": True,
                    "servername": "edge-b.example.com",
                    "network": "tcp",
                    "flow": "xtls-rprx-vision",
                    "client-fingerprint": "chrome",
                }]),
                encoding="utf-8",
            )
            sb_mob = reg_sup / "mobile_sub_singbox.json"
            mh_mob = reg_sup / "mobile_sub_mihomo.yaml"
            mob_cfg_path = reg_sup / "mobile_multi_prof.json"
            mob_cfg_path.write_text(
                json.dumps({
                    "schemaVersion": 2,
                    "routingMode": "dual",
                    "serverIp": "203.0.113.10",
                    "visionPort": 443,
                    "xhttpPort": 8443,
                    "serverName": "edge.example.com",
                    "uuid": DUMMY_UUID,
                    "publicKey": DUMMY_PUB,
                    "shortId": "a1b2c3d4",
                    "vpsCountryCode": "DE",
                    "enabledDirections": ["RU"],
                    "forbidDirectByDirection": {"RU": True},
                    "subscriptions": [
                        {"id": "SUBA", "name": "SubA", "url": "https://sub-a.example.com/api", "enabled": True},
                        {"id": "SUBB", "name": "SubB", "url": "https://sub-b.example.com/api", "enabled": True},
                    ],
                    "outputPath": str(sb_mob),
                    "outputMihomoPath": str(mh_mob),
                }, indent=2),
                encoding="utf-8",
            )
            sr_mob = subprocess.run(
                [
                    sys.executable, str(SUBGEN_SRC),
                    "--config", str(mob_cfg_path),
                    "--cache", str(reg_sup / "provider_cache.json"),
                    "--offline-cache",
                    "--mobile",
                    "--secret", "test_bearer_secret",
                ],
                env=reg_env, capture_output=True, text=True, timeout=60,
            )
            if sr_mob.returncode != 0 or not sb_mob.exists() or not mh_mob.exists():
                print(f"[FAIL] Regression gate B4: mobile multi-sub subgen failed:\n{sr_mob.stdout}{sr_mob.stderr}", file=sys.stderr)
                return False

            sb_mob_txt = sb_mob.read_text(encoding="utf-8")
            mh_mob_txt = mh_mob.read_text(encoding="utf-8")
            if sb_mob_txt.lstrip().startswith("mixed-port:"):
                print("[FAIL] Regression gate B4: sing-box mobile output contains mihomo YAML!", file=sys.stderr)
                ok = False
            sb_mob_obj = json.loads(sb_mob_txt)
            if not isinstance(sb_mob_obj, dict) or not (sb_mob_obj.get("outbounds") or []):
                print("[FAIL] Regression gate B4: sing-box mobile JSON missing outbounds", file=sys.stderr)
                ok = False
            for tag in ("[SubA]", "[SubB]"):
                if tag not in sb_mob_txt or tag not in mh_mob_txt:
                    print(f"[FAIL] Regression gate B4: missing multi-sub tag '{tag}' in mobile configs", file=sys.stderr)
                    ok = False

            # B9a / B10a / B11 / B15 checks on mobile outputs
            tun_ib = next((ib for ib in (sb_mob_obj.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
            for ex_cidr in (tun_ib.get("route_exclude_address") or []):
                if ipaddress.ip_address("172.19.0.2") in ipaddress.ip_network(str(ex_cidr), strict=False):
                    print(f"[FAIL] Regression gate B9: TUN DNS 172.19.0.2 excluded by '{ex_cidr}'!", file=sys.stderr)
                    ok = False
            sb_rules = (sb_mob_obj.get("route") or {}).get("rules") or []
            idx_p53 = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and r.get("port") == [53] and r.get("action") == "hijack-dns"), -1)
            idx_priv = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and r.get("ip_is_private") is True), -1)
            if idx_p53 < 0 or (idx_priv >= 0 and idx_p53 >= idx_priv):
                print("[FAIL] Regression gate B9: port 53 hijack-dns must appear before ip_is_private", file=sys.stderr)
                ok = False
            sb_dns_srvs = {s.get("tag"): s for s in ((sb_mob_obj.get("dns") or {}).get("servers") or []) if isinstance(s, dict)}
            if sb_dns_srvs.get("dns-controld", {}).get("detour") != "VPN Авто" or "VPS" not in str(sb_dns_srvs.get("dns-rethink", {}).get("detour") or ""):
                print("[FAIL] Regression gate B10: dual DoH must detour primary via VPN Авто and Rethink fallback via VPS", file=sys.stderr)
                ok = False
            gv_rule = next((r for r in sb_rules if isinstance(r, dict) and "googlevideo.com" in (r.get("domain_suffix") or [])), None)
            gv_sufs = (gv_rule.get("domain_suffix") or []) if gv_rule else []
            for req_dom in ("gvt1.com", "cdninstagram.com", "linkedin.com", "figma.com", "notion.so", "discord.com", "ttvnw.net"):
                if req_dom not in gv_sufs:
                    print(f"[FAIL] Regression gate B9: GLOBAL_STREAMING_DOMAINS missing '{req_dom}' rule", file=sys.stderr)
                    ok = False

            if "fdfe:dcba:9876::1/126" not in (tun_ib.get("address") or []):
                print("[FAIL] Regression gate B10: mobile TUN missing IPv6 intercept fdfe:dcba:9876::1/126", file=sys.stderr)
                ok = False
            if tun_ib.get("stack") != "gvisor" or tun_ib.get("mtu") != 1400:
                print(f"[FAIL] Regression gate B11: mobile TUN must use stack=gvisor + mtu=1400 (got {tun_ib.get('stack')}/{tun_ib.get('mtu')})", file=sys.stderr)
                ok = False
            if tun_ib.get("udp_mapping") != "endpoint_independent" or tun_ib.get("udp_filtering") != "endpoint_independent" or tun_ib.get("udp_timeout") != "5m":
                print("[FAIL] Regression gate B10: mobile TUN missing endpoint_independent udp_mapping/udp_filtering + 5m udp_timeout", file=sys.stderr)
                ok = False
            sb_dns_obj = sb_mob_obj.get("dns") or {}
            sb_exp_obj = sb_mob_obj.get("experimental") or {}
            if sb_dns_obj.get("reverse_mapping") is not True or (sb_exp_obj.get("cache_file") or {}).get("store_dns") is not True or "clash_api" in sb_exp_obj:
                print("[FAIL] Regression gate B11: mobile sing-box must enable reverse_mapping + store_dns and omit clash_api", file=sys.stderr)
                ok = False
            sb_real_dns_sufs = {str(s).lower() for r in (sb_dns_obj.get("rules") or []) if isinstance(r, dict) and r.get("server") != "dns-fakeip" for sr in dns_rule_iter_leaf(r) for s in (sr.get("domain_suffix") or [])}
            sb_real_dns_doms = {str(d).lower() for r in (sb_dns_obj.get("rules") or []) if isinstance(r, dict) and r.get("server") != "dns-fakeip" for sr in dns_rule_iter_leaf(r) for d in (sr.get("domain") or [])}
            if "push.apple.com" not in sb_real_dns_sufs or "mtalk.google.com" not in sb_real_dns_sufs or "edge.example.com" not in sb_real_dns_doms:
                print("[FAIL] Regression gate B11: mobile sing-box Real-IP DNS missing push.apple.com / mtalk.google.com / edge.example.com", file=sys.stderr)
                ok = False
            sb_route_ports = {int(p) for r in sb_rules if isinstance(r, dict) for p in (r.get("port") or []) if isinstance(p, int)}
            if not {5222, 5223, 5228}.issubset(sb_route_ports):
                print(f"[FAIL] Regression gate B11: mobile sing-box missing TCP Push/WhatsApp ports 5222/5223/5228 (got {sorted(sb_route_ports)})", file=sys.stderr)
                ok = False
            if "connect.rom.miui.com" not in sb_mob_txt or "chat.global.xiaomi.net" not in sb_mob_txt or "95.161.64.0/20" not in sb_mob_txt:
                print("[FAIL] Regression gate B11: mobile sing-box missing Xiaomi/Poco HyperOS captive/MiPush or Telegram 95.161.64.0/20", file=sys.stderr)
                ok = False
            tun_excls = tun_ib.get("route_exclude_address") or []
            if "fe80::/10" not in tun_excls or "fc00::/7" in tun_excls or "255.255.255.255/32" in tun_excls or "::1/128" in tun_excls or "127.0.0.0/8" in tun_excls:
                print("[FAIL] Regression gate B10: mobile route_exclude_address invariants violated", file=sys.stderr)
                ok = False
            if "- ::1/128" in mh_mob_txt:
                print("[FAIL] Regression gate B10: mobile mihomo.yaml must omit ::1/128 from route-exclude-address", file=sys.stderr)
                ok = False
            idx_v6_rej = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and r.get("ip_version") == 6 and r.get("action") == "reject"), -1)
            idx_stun = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and set(r.get("protocol") or []) >= {"stun", "dtls"} and not r.get("rule_set")), -1)
            idx_quic = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
            has_geoip_ru_stun = any(isinstance(r, dict) and "stun" in (r.get("protocol") or []) and "geoip-ru" in (r.get("rule_set") or []) for r in sb_rules)
            has_geoip_ru_stun_ports = any(isinstance(r, dict) and 3478 in (r.get("port") or []) and "geoip-ru" in (r.get("rule_set") or []) for r in sb_rules)
            if idx_v6_rej < 0 or idx_stun < 0 or idx_quic < 0 or idx_stun >= idx_quic or has_geoip_ru_stun or not has_geoip_ru_stun_ports:
                print("[FAIL] Regression gate B10: IPv6 reject, stun/dtls above QUIC reject, or geoip-ru P2P protection mismatch", file=sys.stderr)
                ok = False
            if "91.105.192.0/23" not in sb_mob_txt or "91.105.192.0/23" not in mh_mob_txt:
                print("[FAIL] Regression gate B10: missing Telegram 91.105.192.0/23 CIDR in mobile configs", file=sys.stderr)
                ok = False

            sb_outs = {o.get("tag"): o for o in (sb_mob_obj.get("outbounds") or []) if isinstance(o, dict)}
            if any(t in sb_outs for t in ("Звонки", "📞 Звонки", "VPS (Звонки)", "VPS DE · Звонки Авто", "VPN Авто · DE")):
                print("[FAIL] Regression gate B10: Calls selector & desktop-only VPN Авто · DE must stay omitted on mobile", file=sys.stderr)
                ok = False
            if (sb_outs.get("Push") or {}).get("default") != "VPN Авто" or (sb_outs.get("DIRECT") or {}).get("tcp_keep_alive") != "30s":
                print("[FAIL] Regression gate B11: mobile Push must default to VPN Авто and DIRECT must set 30s tcp_keep_alive", file=sys.stderr)
                ok = False
            calls_o = sb_outs.get("Звонки Авто") or {}
            if (
                calls_o.get("type") != "urltest"
                or calls_o.get("interval") != "1m"
                or calls_o.get("idle_timeout") != "15m"
                or calls_o.get("tolerance") != 60
                or "VPS DE · Основной" not in (calls_o.get("outbounds") or [])
                or "VPS DE · Fallback SNI" in (calls_o.get("outbounds") or [])
                or any("→ VPS" in str(x) or "Hysteria2" in str(x) or str(x) == "VPN Авто" for x in (calls_o.get("outbounds") or []))
                or calls_o.get("interrupt_exist_connections") is not False
            ):
                print(f"[FAIL] Regression gate B10: mobile Звонки Авто invalid (got {calls_o})", file=sys.stderr)
                ok = False
            vps_o = sb_outs.get("VPS DE · Vision") or {}
            vps_o_outs = vps_o.get("outbounds") or []
            if (
                vps_o.get("type") != "urltest"
                or vps_o.get("interval") != "5m"
                or vps_o.get("idle_timeout") != "10m"
                or vps_o.get("tolerance") != 120
                or vps_o.get("interrupt_exist_connections") is not False
                or not vps_o_outs
                or vps_o_outs[0] != "VPS DE · Основной"
                or "VPN → VPS #1" not in vps_o_outs
            ):
                print(f"[FAIL] Regression gate B10: mobile VPS DE · Vision invalid (got {vps_o})", file=sys.stderr)
                ok = False
            chain_o = sb_outs.get("VPN Авто → VPS DE · Vision") or {}
            if chain_o.get("type") != "urltest" or chain_o.get("interval") != "1m" or chain_o.get("tolerance") != 80 or chain_o.get("idle_timeout") != "15m" or chain_o.get("interrupt_exist_connections") is not False:
                print(f"[FAIL] Regression gate B10: mobile flat VPN Авто → VPS mismatch: {chain_o}", file=sys.stderr)
                ok = False
            if (sb_outs.get("VPS DE · Основной") or {}).get("connect_timeout") != "5s" or (sb_outs.get("VPN → VPS #1") or {}).get("connect_timeout") != "8s":
                print("[FAIL] Regression gate B10: sing-box connect_timeout must be 5s (1-hop) and 8s (2-hop chain)", file=sys.stderr)
                ok = False
            if "IP-CIDR6,::/0,REJECT,no-resolve" not in mh_mob_txt or "ipv6: true" not in mh_mob_txt or "inet6-address:" not in mh_mob_txt:
                print("[FAIL] Regression gate B10: mihomo mobile missing IPv6 reject settings", file=sys.stderr)
                ok = False
            if (
                "udp: true" not in mh_mob_txt
                or "interval: 25" not in mh_mob_txt
                or "timeout: 3000" not in mh_mob_txt
                or "keep-alive-idle: 30" not in mh_mob_txt
                or "keep-alive-interval: 10" not in mh_mob_txt
                or "stack: gvisor" not in mh_mob_txt
                or "mtu: 1400" not in mh_mob_txt
                or '"edge.example.com"' not in mh_mob_txt
            ):
                print("[FAIL] Regression gate B10: mihomo mobile stability/fake-ip-filter invariants missing", file=sys.stderr)
                ok = False
            if "ports: [443, 8443, 5223, 2197, 5228-5230]" not in mh_mob_txt or "connect.rom.miui.com" not in mh_mob_txt or "chat.global.xiaomi.net" not in mh_mob_txt:
                print("[FAIL] Regression gate B11: mihomo mobile sniffer/HyperOS parity failed", file=sys.stderr)
                ok = False
            if "push.apple.com" not in mh_mob_txt or "mtalk.google.com" not in mh_mob_txt or "DST-PORT,5222" not in mh_mob_txt:
                print("[FAIL] Regression gate B11: mihomo mobile missing push.apple.com / mtalk.google.com / DST-PORT,5222", file=sys.stderr)
                ok = False
            idx_mh_push = mh_mob_txt.lower().find("dst-port,5223")
            idx_mh_quic = mh_mob_txt.lower().find("and,((network,udp),(dst-port,443)),reject")
            if idx_mh_quic < 0 or idx_mh_push < 0 or idx_mh_push >= idx_mh_quic:
                print("[FAIL] Regression gate B11: mihomo mobile Push rule (5223) must precede UDP/443 QUIC REJECT", file=sys.stderr)
                ok = False
            if "force-dns-mapping: true" not in mh_mob_txt or "endpoint-independent-nat: true" not in mh_mob_txt:
                print("[FAIL] Regression gate B10: mihomo mobile missing force-dns-mapping or endpoint-independent-nat", file=sys.stderr)
                ok = False
            if (
                not re.search(r'- name: "Звонки Авто"\n\s+type: fallback\n\s+hidden: true[\s\S]*?- "VPN Авто"', mh_mob_txt)
                or not re.search(r'- name: "VPN Авто"\n\s+type: fallback\n\s+hidden: true', mh_mob_txt)
                or not re.search(r'- name: "VPS DE · Vision"\n\s+type: fallback\n\s+hidden: true[\s\S]*?- "VPS DE · Основной"[\s\S]*?- "VPN Авто → VPS DE · Vision"', mh_mob_txt)
            ):
                print("[FAIL] Regression gate B10: mihomo internal auto-groups invalid", file=sys.stderr)
                ok = False
            if re.search(r'- name: "(?:📞 )?Звонки"\n', mh_mob_txt):
                print("[FAIL] Regression gate B10: mihomo user-facing Звонки select category must stay hidden", file=sys.stderr)
                ok = False
            for req_sb_tok in ('"tcp_keep_alive": "30s"', '"tcp_keep_alive_interval": "10s"', '"connect_timeout": "5s"', '"connect_timeout": "8s"', '"idle_timeout": "15m"'):
                if req_sb_tok not in sb_mob_txt:
                    print(f"[FAIL] Regression gate B10: mobile sing-box missing stability field {req_sb_tok}", file=sys.stderr)
                    ok = False
            sb_mob_route_obj = sb_mob_obj.get("route") or {}
            if "default_network_strategy" in sb_mob_route_obj or not str((sb_exp_obj.get("cache_file") or {}).get("cache_id") or "").startswith("sk-"):
                print("[FAIL] Regression gate B10: mobile sing-box cache_file.cache_id / default_network_strategy invalid", file=sys.stderr)
                ok = False
            fast_b10 = sb_outs.get("VPN Быстрый Авто") or {}
            res_b10 = sb_outs.get("VPN Резерв Авто") or {}
            vpn_auto_b10 = sb_outs.get("VPN Авто") or {}
            if fast_b10.get("interval") != "2m" or fast_b10.get("idle_timeout") != "15m" or fast_b10.get("tolerance") != 100 or fast_b10.get("interrupt_exist_connections") is not False:
                print("[FAIL] Regression gate B10: mobile VPN Быстрый Авто invalid", file=sys.stderr)
                ok = False
            if res_b10.get("interval") != "5m" or res_b10.get("idle_timeout") != "10m" or res_b10.get("interrupt_exist_connections") is not False:
                print("[FAIL] Regression gate B10: mobile VPN Резерв Авто invalid", file=sys.stderr)
                ok = False
            if vpn_auto_b10.get("interval") != "2m" or vpn_auto_b10.get("idle_timeout") != "15m" or vpn_auto_b10.get("tolerance") != 80 or vpn_auto_b10.get("interrupt_exist_connections") is not False:
                print("[FAIL] Regression gate B10: mobile VPN Авто invalid", file=sys.stderr)
                ok = False

            # B15
            idx_sniff = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and r.get("action") == "sniff"), -1)
            sniff_rule = sb_rules[idx_sniff] if idx_sniff >= 0 else {}
            sniff_cidrs = sniff_rule.get("ip_cidr") or []
            if idx_v6_rej < 0 or idx_sniff < 0 or idx_v6_rej >= idx_sniff:
                print("[FAIL] Regression gate B15: ip_version=6 reject must precede sniff", file=sys.stderr)
                ok = False
            if sniff_rule.get("invert") is not True or "149.154.160.0/20" not in sniff_cidrs or "109.239.140.0/24" not in sniff_cidrs:
                print("[FAIL] Regression gate B15: mobile sing-box sniff rule must invert Telegram MTProto CIDRs", file=sys.stderr)
                ok = False
            for req_tg in ("91.108.24.0/21", "91.108.32.0/19", "109.239.140.0/24", "telegra.ph", "graph.org"):
                if req_tg not in sb_mob_txt or req_tg not in mh_mob_txt:
                    print(f"[FAIL] Regression gate B15: mobile configs missing Telegram target '{req_tg}'", file=sys.stderr)
                    ok = False
            mh_skip_blk = mh_mob_txt.split("skip-dst-address:", 1)[1].split("tun:", 1)[0] if "skip-dst-address:" in mh_mob_txt else ""
            if "149.154.160.0/20" not in mh_skip_blk or "91.108.56.0/22" not in mh_skip_blk or "109.239.140.0/24" not in mh_skip_blk:
                print("[FAIL] Regression gate B15: mobile mihomo skip-dst-address must exclude Telegram MTProto CIDRs", file=sys.stderr)
                ok = False

            # B16 + mihomo-ios.yaml + sing-box-ios.json
            if (
                len((sb_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []) > 6
                or len((sb_outs.get("VPN Резерв Авто") or {}).get("outbounds") or []) > 4
                or len((sb_outs.get("Звонки Авто") or {}).get("outbounds") or []) > 5
                or "VPN Игры Авто" in sb_outs
                or len((sb_outs.get("VPN Авто → VPS DE · Vision") or {}).get("outbounds") or []) > 6
            ):
                print("[FAIL] Regression gate B16: mobile sing-box urltest pools exceed OOM RAM caps or include duplicate VPN Игры Авто", file=sys.stderr)
                ok = False
            mh_ios_mob = mh_mob.with_name("mihomo-ios.yaml")
            if not mh_ios_mob.exists():
                print("[FAIL] Regression gate B16: --mobile subgen must emit sibling mihomo-ios.yaml", file=sys.stderr)
                ok = False
            else:
                mh_ios_txt = mh_ios_mob.read_text(encoding="utf-8")
                mh_ios_head = mh_ios_txt.split("rules:", 1)[0]
                if (
                    "stack: mips" not in mh_ios_head
                    or "mtu: 1280" not in mh_ios_head
                    or "auto-detect-interface: false" not in mh_ios_head
                    or "geodata-loader: memconservative" not in mh_ios_head
                    or "tcp-concurrent: false" not in mh_ios_head
                    or "log-level: error" not in mh_ios_head
                    or "find-process-mode: off" not in mh_ios_head
                    or "store-fake-ip: false" not in mh_ios_head
                    or "255.255.255.255/32" not in mh_ios_head
                    or "- ::1/128" in mh_ios_head
                    or "support-x25519mlkem768: true" not in mh_ios_head
                    or "PROCESS-NAME" in mh_ios_txt
                ):
                    print("[FAIL] Regression gate B16: mihomo-ios.yaml OOM/mips invariants failed", file=sys.stderr)
                    ok = False
                if mh_bin:
                    r_mh_ios = subprocess.run([mh_bin, "-t", "-d", str(reg_sup), "-f", str(mh_ios_mob)], capture_output=True, text=True, timeout=30)
                    if r_mh_ios.returncode != 0:
                        print(f"[FAIL] Regression gate B16: mihomo -t failed on mihomo-ios.yaml:\n{r_mh_ios.stdout}{r_mh_ios.stderr}", file=sys.stderr)
                        ok = False

            sb_ios_mob = sb_mob.with_name("sing-box-ios.json")
            if not sb_ios_mob.exists():
                print("[FAIL] Regression gate B16: --mobile subgen must emit sibling sing-box-ios.json", file=sys.stderr)
                ok = False
            else:
                sb_ios_obj = json.loads(sb_ios_mob.read_text(encoding="utf-8"))
                ios_tun = next((ib for ib in (sb_ios_obj.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
                ios_route = sb_ios_obj.get("route") if isinstance(sb_ios_obj.get("route"), dict) else {}
                ios_cache_id = str(((sb_ios_obj.get("experimental") or {}).get("cache_file") or {}).get("cache_id") or "")
                ios_excls = ios_tun.get("route_exclude_address") or []
                if ios_tun.get("stack") != "system" or ios_tun.get("mtu") != 1400 or ios_route.get("auto_detect_interface") is not True or "default_network_strategy" in ios_route or not ios_cache_id.startswith("sk-") or "::1/128" in ios_excls or "127.0.0.0/8" in ios_excls or "255.255.255.255/32" not in ios_excls:
                    print("[FAIL] Regression gate B16: sing-box-ios.json system/mtu/cache_id/route_exclude_address invalid", file=sys.stderr)
                    ok = False
                if sb_bin:
                    r_sb_ios = subprocess.run([sb_bin, "check", "-c", str(sb_ios_mob)], capture_output=True, text=True, timeout=30)
                    if r_sb_ios.returncode != 0:
                        print(f"[FAIL] Regression gate B16: sing-box check failed on sing-box-ios.json:\n{r_sb_ios.stderr}", file=sys.stderr)
                        ok = False

            # Stress tests for iOS pool limits & <=28 cap
            b16_stress_nodes = (
                [{"name": f"🇩🇪 Франкфурт #{i}", "type": "vless", "server": f"198.51.100.{10 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(15)]
                + [{"name": f"🇧🇷 Сан-Паулу #{i}", "type": "vless", "server": f"198.51.100.{40 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(10)]
            )
            b16_stress_obj = mod.build_singbox_config({
                **_base_state(),
                "sniFallbackEnabled": True,
                "sniFallbackDomain": "dl.google.com",
                "fallbackVisionPort": 8444,
                "subscriptions": [{"id": "SUBS", "name": "SubStress", "url": "https://sub-s.example.com/api", "enabled": True}],
            }, b16_stress_nodes, mobile=True, ios=True)
            b16_outs = {o.get("tag"): o for o in (b16_stress_obj.get("outbounds") or []) if isinstance(o, dict)}
            b16_tun = next((ib for ib in (b16_stress_obj.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
            if (
                len((b16_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []) != 6
                or len((b16_outs.get("VPN Резерв Авто") or {}).get("outbounds") or []) != 4
                or len((b16_outs.get("Звонки Авто") or {}).get("outbounds") or []) != 5
                or len((b16_outs.get("VPN Авто → VPS DE · Vision") or {}).get("outbounds") or []) != 4
                or "VPN Игры Авто" in b16_outs
                or len((b16_outs.get("VPN Ручной") or {}).get("outbounds") or []) != 25
                or b16_tun.get("stack") != "system"
                or b16_tun.get("mtu") != 1400
            ):
                print("[FAIL] Regression gate B16: 25-node stress pool limits / stack=system verification failed", file=sys.stderr)
                ok = False

            b16_40_nodes = (
                [{"name": f"🇩🇪 Франкфурт #{i} [SubA]", "type": "vless", "server": f"198.51.100.{10 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(15)]
                + [{"name": f"🇳🇱 Амстердам #{i} [SubB]", "type": "vless", "server": f"198.51.100.{40 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(15)]
                + [{"name": f"🇧🇷 Сан-Паулу #{i} [SubA]", "type": "vless", "server": f"198.51.100.{70 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(10)]
            )
            b16_40_obj = mod.build_singbox_config(_base_state(), b16_40_nodes, mobile=True, ios=True)
            b16_40_outs = {o.get("tag"): o for o in (b16_40_obj.get("outbounds") or []) if isinstance(o, dict)}
            b16_40_manual = (b16_40_outs.get("VPN Ручной") or {}).get("outbounds") or []
            if len(b16_40_manual) > 28 or len(b16_40_manual) < 12:
                print(f"[FAIL] Regression gate B16: 40-node iOS outbound cap failed (VPN Ручной={len(b16_40_manual)})", file=sys.stderr)
                ok = False
            rc40, err40 = run_singbox_check(b16_40_obj, sb_bin)
            if rc40 != 0:
                print(f"[FAIL] Regression gate B16: 40-node sing-box-ios.json check failed:\n{err40}", file=sys.stderr)
                ok = False

            b16_wl_45_nodes = list(b16_40_nodes) + [
                {
                    "name": f"🇩🇪 Франкфурт #{i} Whitelist2",
                    "type": "vless",
                    "server": f"198.51.100.{90 + i}",
                    "port": 443,
                    "uuid": DUMMY_UUID,
                    "network": "ws",
                    "tls": True,
                    "servername": "cdn.example.com",
                    "ws-opts": {"path": "/ws", "headers": {"Host": f"front{i}.example.com"}},
                }
                for i in range(5)
            ]
            b16_wl_obj = mod.build_singbox_config({
                **_base_state(),
                "sniFallbackEnabled": True,
                "sniFallbackDomain": "dl.google.com",
                "fallbackVisionPort": 8444,
            }, b16_wl_45_nodes, mobile=True, ios=True)
            b16_wl_outs = {o.get("tag"): o for o in (b16_wl_obj.get("outbounds") or []) if isinstance(o, dict)}
            b16_wl_grp = b16_wl_outs.get("VPN (БС) Авто") or {}
            b16_wl_auto = (b16_wl_outs.get("VPN Авто") or {}).get("outbounds") or []
            b16_wl_bs_chain = b16_wl_outs.get("VPN (БС) Авто → VPS DE · Vision") or {}
            b16_wl_world = (b16_wl_outs.get("Весь мир") or {}).get("outbounds") or []
            b16_wl_chain_members = (b16_wl_outs.get("VPN Авто → VPS DE · Vision") or {}).get("outbounds") or []
            b16_wl_manual = (b16_wl_outs.get("VPN Ручной") or {}).get("outbounds") or []
            if (
                len(b16_wl_grp.get("outbounds") or []) != 4
                or b16_wl_grp.get("interval") != "3m"
                or b16_wl_grp.get("idle_timeout") != "10m"
                or len(b16_wl_chain_members) != 4
                or any("(SNI)" in str(x) or "БС" in str(x) for x in b16_wl_chain_members)
                or b16_wl_bs_chain.get("outbounds") != ["VPN → VPS (БС) #1", "VPN → VPS (БС) #2", "VPN → VPS (БС) #3"]
                or b16_wl_bs_chain.get("interval") != "3m"
                or b16_wl_bs_chain.get("idle_timeout") != "10m"
                or "VPN (БС) Авто" in b16_wl_auto
                or "VPN (БС) Авто → VPS DE · Vision" not in b16_wl_world
                or "VPN (БС) Авто" not in b16_wl_world
                or len(b16_wl_manual) > 28
            ):
                print("[FAIL] Regression gate B16: iOS >28-node Whitelist pool/chain isolation failed", file=sys.stderr)
                ok = False

            # B16b Xray JSON array БС extraction
            xray_bs_json = json.dumps([
                {
                    "remarks": "⬇️ White List bypasses ⬇️",
                    "outbounds": [{
                        "tag": "proxy-decoy-banner",
                        "protocol": "vless",
                        "settings": {"vnext": [{"address": "198.51.100.1", "port": 443, "users": [{"id": "00000000-0000-4000-8000-000000000001"}]}]},
                        "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"serverName": "a.example.com", "publicKey": DUMMY_PUB, "shortId": "1234"}},
                    }],
                },
                {
                    "remarks": "🇨🇭⚪Switzerland (БС-1)☁️",
                    "outbounds": [
                        {
                            "tag": "proxy-decoy-node",
                            "protocol": "vless",
                            "settings": {"vnext": [{"address": "198.51.100.2", "port": 443, "users": [{"id": "00000000-0000-4000-8000-000000000002"}]}]},
                            "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"serverName": "a.example.com", "publicKey": DUMMY_PUB, "shortId": "1234"}},
                        },
                        {
                            "tag": "proxy-wl-198-51-100-71-direct",
                            "protocol": "vless",
                            "settings": {"vnext": [{"address": "198.51.100.71", "port": 443, "users": [{"id": "00000000-0000-4000-8000-000000000003", "flow": ""}]}]},
                            "streamSettings": {
                                "network": "ws",
                                "wsSettings": {"path": "/ws", "host": "198.51.100.72", "headers": {}},
                                "security": "tls",
                                "tlsSettings": {"serverName": "198.51.100.72", "fingerprint": "firefox", "alpn": ["http/1.1"], "verifyPeerCertByName": "front.example.com"},
                                "finalmask": {"tcp": [{"type": "fragment", "settings": {"delay": "0", "length": "10-20", "packets": "tlshello"}}]},
                            },
                        },
                    ],
                },
                {
                    "remarks": "🇹🇷⚪Turkey (БС-3)☁️",
                    "outbounds": [
                        {
                            "tag": "proxy-decoy-xhttp",
                            "protocol": "vless",
                            "settings": {"vnext": [{"address": "198.51.100.3", "port": 443, "users": [{"id": "00000000-0000-4000-8000-000000000004"}]}]},
                            "streamSettings": {"network": "tcp", "security": "reality", "realitySettings": {"serverName": "a.example.com", "publicKey": DUMMY_PUB, "shortId": "1234"}},
                        },
                        {
                            "tag": "proxy-wl-xhttp-direct",
                            "protocol": "vless",
                            "settings": {"vnext": [{"address": "198.51.100.73", "port": 9443, "users": [{"id": "00000000-0000-4000-8000-000000000005"}]}]},
                            "streamSettings": {
                                "network": "xhttp",
                                "xhttpSettings": {"mode": "stream-one", "path": "/api/wl", "extra": {"xPaddingBytes": "50-150"}},
                                "security": "reality",
                                "realitySettings": {"serverName": "x.example.com", "publicKey": DUMMY_PUB, "shortId": "1234", "fingerprint": "firefox"},
                            },
                        },
                    ],
                },
            ])
            xray_ext = mod.parse_xray_json_array_nodes(xray_bs_json, whitelist_only=True)
            xray_ws = next((x for x in xray_ext if "БС-1" in str(x.get("name") or "")), {})
            xray_xh = next((x for x in xray_ext if "БС-3" in str(x.get("name") or "")), {})
            if (
                len(xray_ext) != 2
                or xray_ws.get("server") != "198.51.100.71"
                or xray_ws.get("skip-cert-verify") != "true"
                or xray_ws.get("tls-fragment") != "true"
                or ((xray_ws.get("ws-opts") or {}).get("headers") or {}).get("Host") != "198.51.100.72"
                or xray_ws.get("_supplementary_wl") is not True
                or xray_xh.get("server") != "198.51.100.73"
                or xray_xh.get("network") != "xhttp"
                or (xray_xh.get("xhttp-opts") or {}).get("mode") != "stream-one"
                or (xray_xh.get("xhttp-opts") or {}).get("path") != "/api/wl"
                or (xray_xh.get("xhttp-opts") or {}).get("x-padding-bytes") != "50-150"
                or xray_xh.get("_supplementary_wl") is not True
            ):
                print(f"[FAIL] Regression gate B16b: parse_xray_json_array_nodes failed: {xray_ext}", file=sys.stderr)
                ok = False
            else:
                b16b_nodes = [
                    {"name": "🇩🇪 Франкфурт", "type": "vless", "server": "198.51.100.11", "port": 443, "uuid": "00000000-0000-4000-8000-000000000011", "tls": "true", "servername": "edge.example.com"},
                    *xray_ext,
                ]
                b16b_state = {**_base_state(), "subscriptions": [{"id": "SUB1", "name": "Sub1", "url": "https://sub-x.example.com/api", "enabled": True}]}
                b16b_sb = mod.build_singbox_config(b16b_state, b16b_nodes, mobile=True, ios=True)
                b16b_mh = mod.build_mihomo_config(b16b_state, b16b_nodes, mobile=True)
                b16b_outs = {o.get("tag"): o for o in (b16b_sb.get("outbounds") or []) if isinstance(o, dict)}
                b16b_bs_leaf = b16b_outs.get("🇨🇭⚪Switzerland (БС-1)☁️") or {}
                b16b_bs_tls = b16b_bs_leaf.get("tls") or {}
                b16b_wl_grp = (b16b_outs.get("VPN (БС) Авто") or {}).get("outbounds") or []
                b16b_chain = (b16b_outs.get("VPN Авто → VPS DE · Vision") or {}).get("outbounds") or []
                b16b_bs_chain = (b16b_outs.get("VPN (БС) Авто → VPS DE · Vision") or {}).get("outbounds") or []
                b16b_mh_bs_blk = b16b_mh.split('  - name: "VPN (БС) Авто"\n', 1)[1].split("  - name: ", 1)[0]
                if (
                    "🇨🇭⚪Switzerland (БС-1)☁️" not in b16b_wl_grp
                    or "🇹🇷⚪Turkey (БС-3)☁️" in b16b_outs
                    or "VPN → VPS (БС) #1" in b16b_chain
                    or "VPN → VPS (БС) #1" not in b16b_bs_chain
                    or b16b_bs_tls.get("fragment") is not True
                    or b16b_bs_tls.get("insecure") is not True
                    or b16b_bs_tls.get("alpn") != ["http/1.1"]
                    or ((b16b_bs_leaf.get("transport") or {}).get("headers") or {}).get("Host") != "198.51.100.72"
                    or "🇨🇭⚪Switzerland (БС-1)☁️" not in b16b_mh
                    or "🇹🇷⚪Turkey (БС-3)☁️" not in b16b_mh
                    or "network: xhttp" not in b16b_mh
                    or 'x-padding-bytes: "50-150"' not in b16b_mh
                    or b16b_mh_bs_blk.find("🇹🇷⚪Turkey (БС-3)☁️") < 0
                    or b16b_mh_bs_blk.find("🇨🇭⚪Switzerland (БС-1)☁️") < 0
                    or b16b_mh_bs_blk.find("🇹🇷⚪Turkey (БС-3)☁️") > b16b_mh_bs_blk.find("🇨🇭⚪Switzerland (БС-1)☁️")
                ):
                    print("[FAIL] Regression gate B16b: Xray БС-1/БС-3 sing-box/mihomo wiring mismatch", file=sys.stderr)
                    ok = False
                rc_s, err_s = run_singbox_check(b16b_sb, sb_bin)
                if rc_s != 0:
                    print(f"[FAIL] Regression gate B16b: sing-box check failed:\n{err_s}", file=sys.stderr)
                    ok = False
                rc_m, err_m = run_mihomo_check(b16b_mh, mh_bin, prefix="shytokryto_xray_bs_")
                if rc_m != 0:
                    print(f"[FAIL] Regression gate B16b: mihomo -t failed:\n{err_m}", file=sys.stderr)
                    ok = False
            if mod.resolve_effective_state({"profiles": [{"id": "p1", "autoFallback": False}], "activeProfileId": "p1"}).get("autoFallback") is not False:
                print("[FAIL] Regression gate B16b: resolve_effective_state failed to propagate profile autoFallback", file=sys.stderr)
                ok = False

            # B10c
            mob_sni_fb_obj = mod.build_singbox_config({
                **_base_state(),
                "sniFallbackEnabled": True,
                "sniFallbackDomain": "dl.google.com",
                "fallbackVisionPort": 8444,
                "subscriptions": [{"id": "SUBA", "name": "SubA", "url": "https://sub-a.example.com/api", "enabled": True}],
            }, [{"name": "🇳🇱 Нидерланды, Амстердам", "type": "vless", "server": "198.51.100.11", "port": 443, "uuid": "00000000-0000-4000-8000-0000000000aa", "tls": True, "servername": "edge.example.com"}], mobile=True)
            mob_fb_outs = {o.get("tag"): o for o in (mob_sni_fb_obj.get("outbounds") or []) if isinstance(o, dict)}
            mob_fb_chain = mob_fb_outs.get("VPN Авто → VPS DE · Vision") or {}
            mob_fb_vps = mob_fb_outs.get("VPS DE · Vision") or {}
            mob_fb_vps_list = mob_fb_vps.get("outbounds") or []
            mob_fb_manual = mob_fb_outs.get("VPN Ручной → VPS DE · Vision") or {}
            if (
                any("(SNI)" in str(k) for k in mob_fb_outs)
                or any("Основной" in str(k) and "Авто → VPS" in str(k) for k in mob_fb_outs)
                or mob_fb_chain.get("type") != "urltest"
                or mob_fb_chain.get("interrupt_exist_connections") is not False
                or "VPN → VPS #1" not in (mob_fb_chain.get("outbounds") or [])
                or mob_fb_vps.get("type") != "urltest"
                or mob_fb_vps.get("tolerance") != 120
                or mob_fb_vps.get("interrupt_exist_connections") is not False
                or mob_fb_vps_list != ["VPS DE · Основной", "VPS DE · Fallback SNI", "VPN → VPS #1"]
                or mob_fb_manual.get("type") != "vless"
                or mob_fb_manual.get("server_port") != 443
                or (mob_fb_outs.get("VPN → VPS #1") or {}).get("connect_timeout") != "8s"
            ):
                print("[FAIL] Regression gate B10c: mobile sniFallbackEnabled chain/VPS/manual check failed", file=sys.stderr)
                ok = False

            mob_fb_rules = (mob_sni_fb_obj.get("route") or {}).get("rules") or []
            mob_fb_vps_host_rule = next((r for r in mob_fb_rules if isinstance(r, dict) and "edge.example.com" in (r.get("domain") or [])), {})
            mob_fb_vps_rs_detours = {(r.get("http_client") or {}).get("detour") for r in ((mob_sni_fb_obj.get("route") or {}).get("rule_set") or []) if isinstance(r, dict) and "edge.example.com" in str(r.get("url") or "")}
            mob_fb_ext_rs_detours = {(r.get("http_client") or {}).get("detour") for r in ((mob_sni_fb_obj.get("route") or {}).get("rule_set") or []) if isinstance(r, dict) and "edge.example.com" not in str(r.get("url") or "")}
            mob_fb_dns_srvs = {s.get("tag"): s for s in ((mob_sni_fb_obj.get("dns") or {}).get("servers") or []) if isinstance(s, dict)}
            mob_fb_vps_acc = mob_fb_outs.get("VPS Доступ Авто") or {}
            mob_fb_vps_acc_outs = mob_fb_vps_acc.get("outbounds") or []
            if (
                mob_fb_vps_host_rule.get("outbound") != "VPS Доступ Авто"
                or (mob_fb_vps_rs_detours and mob_fb_vps_rs_detours != {"VPS Доступ Авто"})
                or (mob_fb_ext_rs_detours and mob_fb_ext_rs_detours != {"VPN Авто"})
                or mob_fb_vps_acc.get("url") != "https://edge.example.com/"
                or "VPN Авто" not in mob_fb_vps_acc_outs
                or any(o == "VPS" or o.startswith("VPS ") or o.startswith("VPS·") for o in mob_fb_vps_acc_outs)
                or (mob_fb_dns_srvs.get("dns-rethink") or {}).get("detour") != "VPS DE · Vision"
            ):
                print("[FAIL] Regression gate B10c: vps_hosts/rule_set hairpin-free VPS Доступ Авто check failed", file=sys.stderr)
                ok = False

            vps_only_mob_obj = mod.build_singbox_config({
                **_base_state(),
                "routingMode": "vps_only",
                "sniFallbackEnabled": True,
                "sniFallbackDomain": "dl.google.com",
                "fallbackVisionPort": 8444,
            }, [], mobile=True)
            vps_only_outs = {o.get("tag"): o for o in (vps_only_mob_obj.get("outbounds") or []) if isinstance(o, dict)}
            vps_only_grp = vps_only_outs.get("VPS DE · Vision") or {}
            if vps_only_grp.get("interval") != "2m" or vps_only_grp.get("idle_timeout") != "15m" or any("VPN → VPS" in str(x) or "VPN Авто → VPS" in str(x) for x in (vps_only_grp.get("outbounds") or [])):
                print("[FAIL] Regression gate B10c: vps_only mode must not include 2-hop VPN → VPS fallback", file=sys.stderr)
                ok = False

            # B9 subscription & self-hosted rules checks
            sb_sub_rule = next((r for r in sb_rules if isinstance(r, dict) and "sub-a.example.com" in (r.get("domain") or [])), None)
            if not sb_sub_rule or sb_sub_rule.get("outbound") == "DIRECT":
                print("[FAIL] Regression gate B9: sub-a.example.com must route through World (not DIRECT) in dual mode", file=sys.stderr)
                ok = False
            if "DOMAIN,sub-a.example.com,DIRECT" in mh_mob_txt:
                print("[FAIL] Regression gate B9: mihomo mobile must not route subscription host DIRECT in dual mode", file=sys.stderr)
                ok = False
            if "raw.githubusercontent.com" in sb_mob_txt or "raw.githubusercontent.com" in mh_mob_txt:
                print("[FAIL] Regression gate B9: mobile Self-SNI configs must host rule-sets on VPS (no raw.githubusercontent.com)", file=sys.stderr)
                ok = False

            if sb_bin:
                r_sb_m = subprocess.run([sb_bin, "check", "-c", str(sb_mob)], capture_output=True, text=True, timeout=30)
                if r_sb_m.returncode != 0:
                    print(f"[FAIL] Regression gate B4: sing-box check --mobile failed:\n{r_sb_m.stderr}", file=sys.stderr)
                    ok = False
            if mh_bin:
                r_mh_m = subprocess.run([mh_bin, "-t", "-d", str(reg_sup), "-f", str(mh_mob)], capture_output=True, text=True, timeout=30)
                if r_mh_m.returncode != 0:
                    print(f"[FAIL] Regression gate B4: mihomo -t --mobile failed:\n{r_mh_m.stdout}{r_mh_m.stderr}", file=sys.stderr)
                    ok = False

            # B16c Hysteria2 / TUIC / Torrent isolation
            hy_iso_nodes = [
                {"name": "🇩🇪⚡Германия", "type": "vless", "server": "198.51.100.31", "port": 443, "uuid": DUMMY_UUID, "network": "tcp"},
                {"name": "🇨🇭⚡Швейцария-1", "type": "vless", "server": "198.51.100.32", "port": 8443, "uuid": DUMMY_UUID, "network": "tcp"},
                {"name": "🇮🇹Италия Torrent", "type": "vless", "server": "198.51.100.33", "port": 8443, "uuid": DUMMY_UUID, "network": "tcp"},
                {"name": "🇨🇭🎮Швейцария GAMING", "type": "hysteria2", "server": "198.51.100.34", "port": 8449, "password": "pw", "sni": "edge.example.com"},
            ]
            hy_iso_state = {**_base_state(), "subscriptions": [{"id": "SUBHY", "name": "SubHY", "url": "https://sub-hy.example.com/api", "enabled": True}]}
            hy_sb_desk = mod.build_singbox_config(hy_iso_state, hy_iso_nodes, mobile=False)
            hy_sb_mob = mod.build_singbox_config(hy_iso_state, hy_iso_nodes, mobile=True, ios=True)
            hy_mh_desk = mod.build_mihomo_config(hy_iso_state, hy_iso_nodes, mobile=False)
            hy_mh_mob = mod.build_mihomo_config(hy_iso_state, hy_iso_nodes, mobile=True)
            for _label, _sb_cfg in (("desktop", hy_sb_desk), ("mobile", hy_sb_mob)):
                _outs = {o.get("tag"): o for o in (_sb_cfg.get("outbounds") or []) if isinstance(o, dict)}
                _fast = (_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []
                _calls = (_outs.get("Звонки Авто") or {}).get("outbounds") or []
                _manual = (_outs.get("VPN Ручной") or {}).get("outbounds") or []
                _games = (_outs.get("VPN Игры Авто") or _outs.get("VPN Игры") or {}).get("outbounds") or []
                _chain_dets = [(_outs.get(t) or {}).get("detour") for t in ((_outs.get("VPN Авто → VPS DE · Vision") or _outs.get("VPN Авто → VPS") or {}).get("outbounds") or [])]
                _vps_dialer = (_outs.get("VPN Авто (VPS)") or {}).get("outbounds") or []
                _vpn_ru_o = (_outs.get("VPN РФ") or _outs.get("VPN Россия") or {}).get("outbounds") or []
                if "🇨🇭🎮Швейцария GAMING" in _fast or "🇨🇭🎮Швейцария GAMING" in _calls or "🇨🇭🎮Швейцария GAMING" in _chain_dets or "🇨🇭🎮Швейцария GAMING" in _vps_dialer or "🇨🇭🎮Швейцария GAMING" not in _manual or "🇨🇭🎮Швейцария GAMING" not in _games:
                    print(f"[FAIL] Regression gate B16c ({_label}): Hysteria2 GAMING isolation failed", file=sys.stderr)
                    ok = False
                if "🇨🇭⚡Швейцария-1" not in _fast or "🇮🇹Италия Torrent" in _fast or "🇮🇹Италия Torrent" in _calls or "🇮🇹Италия Torrent" in _chain_dets or "🇮🇹Италия Torrent" in _manual or "🇮🇹Италия Torrent" in _games or "🇮🇹Италия Torrent" in _vps_dialer or "🇮🇹Италия Torrent" in _vpn_ru_o:
                    print(f"[FAIL] Regression gate B16c ({_label}): CH tier1a or strict Torrent exclusion failed", file=sys.stderr)
                    ok = False
            _hy_mh_mob_fast = re.search(r'(?ms)^  - name: "VPN Быстрый Авто"\n(.*?)(?=^  - name:|\Z)', hy_mh_mob)
            _hy_mh_mob_chain = re.search(r'(?ms)^  - name: "VPN Авто → VPS DE · Vision"\n(.*?)(?=^  - name:|\Z)', hy_mh_mob)
            _hy_mh_mob_chain_auto = re.search(r'(?ms)^  - name: "VPN → VPS \(Авто\)"\n(.*?)(?=^  - name:|\Z)', hy_mh_mob)
            _mh_vps_blk_m = re.search(r'(?ms)^  - name: "VPN Авто \(VPS\)"\n(.*?)(?=^  - name:|\Z)', hy_mh_desk)
            if (
                not _hy_mh_mob_fast
                or "🇨🇭🎮Швейцария GAMING" in _hy_mh_mob_fast.group(0)
                or "🇮🇹Италия Torrent" in _hy_mh_mob_fast.group(0)
                or '"VPN Авто · DE"' in hy_mh_mob
                or not _hy_mh_mob_chain
                or "type: url-test" not in _hy_mh_mob_chain.group(0)
                or '- "VPN → VPS #1"' not in _hy_mh_mob_chain.group(0)
                or '- "VPN → VPS (Авто)"' not in _hy_mh_mob_chain.group(0)
                or not _hy_mh_mob_chain_auto
                or 'dialer-proxy: "VPN Авто"' not in _hy_mh_mob_chain_auto.group(0)
                or not _mh_vps_blk_m
                or "🇨🇭🎮Швейцария GAMING" in _mh_vps_blk_m.group(0)
            ):
                print("[FAIL] Regression gate B16c: inline mihomo Hysteria2 GAMING / Torrent / mobile dialer isolation failed", file=sys.stderr)
                ok = False
            _hy_mh_provider_fb = mod.build_mihomo_config(hy_iso_state, raw_nodes_by_sub=None, mobile=True)
            _fb_fast_blk = re.search(r'(?ms)^  - name: "VPN Быстрый Авто"\n(.*?)(?=^  - name:|\Z)', _hy_mh_provider_fb)
            if "override:\n      udp: true" not in _hy_mh_provider_fb or 'exclude-type: "hysteria2|tuic"' not in _hy_mh_provider_fb or '"VPN Авто · DE"' in _hy_mh_provider_fb or not _fb_fast_blk or 'exclude-type: "hysteria2|tuic"' not in _fb_fast_blk.group(0):
                print("[FAIL] Regression gate B16c: proxy-providers fallback mihomo missing override.udp / exclude-type", file=sys.stderr)
                ok = False
            rc_hy_s, err_hy_s = run_singbox_check(hy_sb_mob, sb_bin)
            if rc_hy_s != 0:
                print(f"[FAIL] Regression gate B16c: sing-box check failed:\n{err_hy_s}", file=sys.stderr)
                ok = False
            rc_hy_m, err_hy_m = run_mihomo_check(hy_mh_mob, mh_bin, prefix="shytokryto_hy_iso_")
            if rc_hy_m != 0:
                print(f"[FAIL] Regression gate B16c: mihomo -t failed:\n{err_hy_m}", file=sys.stderr)
                ok = False
    except Exception as exc:
        print(f"[FAIL] Regression gate B4/B16 exception: {exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b12_media_and_balancer(mod) -> bool:
    """B12: Gemini Live, 1-hop STATIC_MEDIA_CDN_DOMAINS, Whitelist2, RR balancing, VK/RU domains."""
    ok = True
    dummy_state = _base_state()
    dummy_nodes = [
        {"name": "🇩🇪 Германия, Франкфурт", "type": "vless", "server": "198.51.100.20", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "de.example.com"},
        {"name": "🇳🇱 Нидерланды, Амстердам", "type": "vless", "server": "198.51.100.21", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "nl.example.com"},
    ]
    try:
        if mod.FAST_EU_RE.search("🇦🇺 Сидней, Австралия") is not None:
            print("[FAIL] Regression gate B12: FAST_EU_RE must NOT match Sydney, Australia", file=sys.stderr)
            ok = False
        if not mod.FAST_EU_RE.search("🇦🇹 Вена, Австрия") or not mod.FAST_EU_RE.search("🇮🇹 Милан, Италия"):
            print("[FAIL] Regression gate B12: FAST_EU_RE must match Austria and Milan, Italy", file=sys.stderr)
            ok = False
        g_dual_sb = mod.build_singbox_config({
            **dummy_state,
            "rules": [{"matchType": "DOMAIN-SUFFIX", "value": "custom-direct.example.org", "target": "DIRECT"}],
        }, dummy_nodes, mobile=True, ios=True)
        g_dual_rules = (g_dual_sb.get("route") or {}).get("rules") or []
        idx_v6 = next((i for i, r in enumerate(g_dual_rules) if isinstance(r, dict) and r.get("ip_version") == 6 and r.get("action") == "reject"), -1)
        idx_tun = next((i for i, r in enumerate(g_dual_rules) if isinstance(r, dict) and "172.19.0.0/30" in (r.get("ip_cidr") or []) and r.get("action") == "reject"), -1)
        idx_priv = next((i for i, r in enumerate(g_dual_rules) if isinstance(r, dict) and r.get("ip_is_private") is True), -1)
        if idx_v6 < 0 or idx_tun < 0 or idx_priv < 0 or idx_v6 >= idx_priv or idx_tun >= idx_priv:
            print("[FAIL] Regression gate B12: ip_version=6 & 172.19.0.0/30 reject must precede ip_is_private", file=sys.stderr)
            ok = False
        g_dual_outs = {o.get("tag"): o for o in (g_dual_sb.get("outbounds") or []) if isinstance(o, dict)}
        g_fast0 = ((g_dual_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or [None])[0]
        g_chain_first_detour = (g_dual_outs.get("VPN → VPS #1") or {}).get("detour")
        if len((g_dual_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []) >= 2 and g_fast0 == g_chain_first_detour:
            print("[FAIL] Regression gate B12: mobile VPN Авто → VPS #1 detour must rotate away from VPN Быстрый Авто[0]", file=sys.stderr)
            ok = False
        idx_dual_gem = next((i for i, r in enumerate(g_dual_rules) if isinstance(r, dict) and "robinfrontend-pa.googleapis.com" in (r.get("domain_suffix") or [])), -1)
        idx_dual_quic = next((i for i, r in enumerate(g_dual_rules) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
        expected_static_cdns = {"ytimg.com", "ggpht.com", "static-cdn.jtvnw.net", "pbs.twimg.com", "cdn.discordapp.com", "i.scdn.co", "i.redd.it", "avatars.githubusercontent.com", "upload.wikimedia.org", "mzstatic.com"}
        yt_thumb_sb = next((r for r in g_dual_rules if isinstance(r, dict) and expected_static_cdns.issubset(set(r.get("domain_suffix") or []))), None)
        idx_yt_thumb_sb = next((i for i, r in enumerate(g_dual_rules) if r is yt_thumb_sb), -1)
        idx_dual_gph_2hop = next((i for i, r in enumerate(g_dual_rules) if isinstance(r, dict) and {"photos.google.com", "googleusercontent.com", "cdninstagram.com"}.issubset(set(r.get("domain_suffix") or []))), -1)
        if idx_dual_gem < 0 or idx_dual_quic < 0 or idx_dual_gem >= idx_dual_quic or not yt_thumb_sb or yt_thumb_sb.get("outbound") != "VPN Авто" or idx_yt_thumb_sb <= idx_dual_quic or idx_dual_gph_2hop < 0 or idx_dual_gph_2hop <= idx_dual_quic:
            print("[FAIL] Regression gate B12: 2-hop Gemini/Photos/STATIC_MEDIA_CDN ordering failed", file=sys.stderr)
            ok = False
        g_1hop_sb = mod.build_singbox_config({**dummy_state, "defaults": {"world": "VPS"}}, dummy_nodes, mobile=True, ios=True)
        g_1hop_rules = (g_1hop_sb.get("route") or {}).get("rules") or []
        idx_1hop_quic = next((i for i, r in enumerate(g_1hop_rules) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
        idx_1hop_media = next((i for i, r in enumerate(g_1hop_rules) if isinstance(r, dict) and {"photos.google.com", "googleusercontent.com", "youtubei.googleapis.com", "instagram.com", "cdninstagram.com", "fbcdn.net", "maps.googleapis.com", "drive.google.com"}.issubset(set(r.get("domain_suffix") or []))), -1)
        if idx_1hop_quic < 0 or idx_1hop_media < 0 or idx_1hop_media >= idx_1hop_quic:
            print("[FAIL] Regression gate B12: direct 1-hop VPS media must precede QUIC REJECT", file=sys.stderr)
            ok = False
        if any(isinstance(r, dict) and "157.240.0.0/16" in (r.get("ip_cidr") or []) and not r.get("network") and not r.get("port") for r in g_dual_rules):
            print("[FAIL] Regression gate B12: WHATSAPP_VOIP_CIDRS must not catch unscoped Meta 443/tcp/udp", file=sys.stderr)
            ok = False
        mi_sb_rule = next((r for r in g_dual_rules if isinstance(r, dict) and "io.mi.com" in (r.get("domain_suffix") or [])), None)
        if not mi_sb_rule or mi_sb_rule.get("outbound") != "VPN Авто":
            print("[FAIL] Regression gate B12: Mi Home in sing-box must route to 1-hop VPN Авто", file=sys.stderr)
            ok = False
        bcast_sb = next((r for r in g_dual_rules if isinstance(r, dict) and r.get("outbound") == "DIRECT" and {"255.255.255.255/32", "224.0.0.0/4"}.issubset(set(r.get("ip_cidr") or []))), None)
        tun_excl_dual_ios = next((ib.get("route_exclude_address") or [] for ib in (g_dual_sb.get("inbounds") or []) if ib.get("type") == "tun"), [])
        g_dual_and = mod.build_singbox_config(dummy_state, dummy_nodes, mobile=True, ios=False)
        tun_excl_dual_and = next((ib.get("route_exclude_address") or [] for ib in (g_dual_and.get("inbounds") or []) if ib.get("type") == "tun"), [])
        if not bcast_sb or "255.255.255.255/32" not in tun_excl_dual_ios or "255.255.255.255/32" in tun_excl_dual_and:
            print("[FAIL] Regression gate B12: route_exclude_address 255.255.255.255/32 iOS vs Android parity failed", file=sys.stderr)
            ok = False
        g_dual_dns_rules = (g_dual_sb.get("dns") or {}).get("rules") or []
        if (g_dual_sb.get("route") or {}).get("default_domain_resolver") != "dns-local" or sum(1 for r in g_dual_dns_rules if isinstance(r, dict) and r.get("action") == "evaluate") != 1:
            print("[FAIL] Regression gate B12: default_domain_resolver / evaluate DNS rule invalid", file=sys.stderr)
            ok = False
        if not any(isinstance(r, dict) and r.get("server") == "dns-local" and "in-addr.arpa" in (r.get("domain_suffix") or []) for r in g_dual_dns_rules):
            print("[FAIL] Regression gate B12: sing-box dns.rules must route in-addr.arpa to dns-local", file=sys.stderr)
            ok = False
        real_sufs_dual = {str(s).lower() for r in g_dual_dns_rules if isinstance(r, dict) and r.get("server") != "dns-fakeip" for sr in dns_rule_iter_leaf(r) for s in (sr.get("domain_suffix") or [])}
        if "ot.io.mi.com" not in real_sufs_dual or "custom-direct.example.org" not in real_sufs_dual:
            print("[FAIL] Regression gate B12: ot.io.mi.com or custom DIRECT domain missing from Real-IP dns-local", file=sys.stderr)
            ok = False
        g_vpn_only = dict(dummy_state, routingMode="vpn_only", defaults={"world": "VPN Авто"})
        g_vpn_sb = mod.build_singbox_config(g_vpn_only, dummy_nodes, mobile=True)
        g_vpn_rules = (g_vpn_sb.get("route") or {}).get("rules") or []
        idx_vo_quic = next((i for i, r in enumerate(g_vpn_rules) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
        idx_vo_gem = next((i for i, r in enumerate(g_vpn_rules) if isinstance(r, dict) and "clients6.google.com" in (r.get("domain_suffix") or [])), -1)
        idx_vo_gph = next((i for i, r in enumerate(g_vpn_rules) if isinstance(r, dict) and {"photos.google.com", "googleusercontent.com", "cdninstagram.com"}.issubset(set(r.get("domain_suffix") or []))), -1)
        idx_vo_yt = next((i for i, r in enumerate(g_vpn_rules) if isinstance(r, dict) and expected_static_cdns.issubset(set(r.get("domain_suffix") or []))), -1)
        if idx_vo_quic < 0 or idx_vo_gem <= idx_vo_quic or idx_vo_gph <= idx_vo_quic or idx_vo_yt <= idx_vo_quic:
            print("[FAIL] Regression gate B12: vpn_only Gemini/Photos/STATIC_MEDIA_CDN must sit below QUIC REJECT", file=sys.stderr)
            ok = False

        g_dual_mh = mod.build_mihomo_config({**dummy_state, "rules": [{"matchType": "DOMAIN-SUFFIX", "value": "custom-direct.example.org", "target": "DIRECT"}]}, raw_nodes_by_sub={"sub-a": dummy_nodes}, mobile=True)
        b12_pol_map, _ = parse_mh_nameserver_policy(g_dual_mh)
        b12_custom_pol = b12_pol_map.get("+.custom-direct.example.org", "")
        b12_dir_ns = get_mh_direct_nameserver(g_dual_mh)
        if "system" not in b12_custom_pol or "freedns.controld.com/p0" not in b12_custom_pol or '    - "+.custom-direct.example.org"' not in g_dual_mh or "system" not in b12_dir_ns or "freedns.controld.com/p0" not in b12_dir_ns:
            print("[FAIL] Regression gate B12: custom DIRECT domain / resilient direct-nameserver missing in mihomo", file=sys.stderr)
            ok = False
        _deg_mh = mod.build_mihomo_config({**dummy_state, "routingMode": "vpn_only"}, raw_nodes_by_sub={"sub-a": []}, mobile=True, degraded_no_nodes=True)
        if not re.search(r'(?m)^    proxies:\n(?:\s+-\s+.+\n)*?\s+-\s+REJECT\s*$', g_dual_mh) or not re.search(r'(?m)^    proxies:\n\s+-\s+"?REJECT"?\s*$', _deg_mh) or "  - MATCH,REJECT\n" not in _deg_mh:
            print("[FAIL] Regression gate B12: mihomo fail-closed REJECT check failed", file=sys.stderr)
            ok = False
        idx_mh_gem = g_dual_mh.find("robinfrontend-pa.googleapis.com")
        idx_mh_gph = g_dual_mh.find("DOMAIN-SUFFIX,photos.google.com,")
        idx_mh_rej = g_dual_mh.lower().find("and,((network,udp),(dst-port,443)),reject")
        if idx_mh_gem < 0 or idx_mh_gem >= idx_mh_rej or idx_mh_gph < 0 or idx_mh_gph <= idx_mh_rej or any(g_dual_mh.find(f"DOMAIN-SUFFIX,{d},VPN Авто") <= idx_mh_rej for d in expected_static_cdns):
            print("[FAIL] Regression gate B12: 2-hop dual mihomo Gemini/CDN/Photos order failed", file=sys.stderr)
            ok = False
        if "DOMAIN-SUFFIX,fbcdn.net,Весь мир" not in g_dual_mh or "DOMAIN-SUFFIX,ttvnw.net,Весь мир" not in g_dual_mh or "DOMAIN-SUFFIX,googlevideo.com,Весь мир" not in g_dual_mh:
            print("[FAIL] Regression gate B12: session media CDNs must stay on Весь мир in mobile mihomo", file=sys.stderr)
            ok = False
        g_1hop_mh = mod.build_mihomo_config({**dummy_state, "defaults": {"world": "VPS"}}, raw_nodes_by_sub={"sub-a": dummy_nodes}, mobile=True)
        idx_1hmh_gph = g_1hop_mh.find("photos.google.com")
        idx_1hmh_ig = g_1hop_mh.find("cdninstagram.com")
        idx_1hmh_rej = g_1hop_mh.lower().find("and,((network,udp),(dst-port,443)),reject")
        if idx_1hmh_gph < 0 or idx_1hmh_ig < 0 or idx_1hmh_rej < 0 or idx_1hmh_gph >= idx_1hmh_rej or idx_1hmh_ig >= idx_1hmh_rej:
            print("[FAIL] Regression gate B12: direct 1-hop VPS mihomo Photos & Instagram must precede QUIC REJECT", file=sys.stderr)
            ok = False
        g_vo_mh = mod.build_mihomo_config(g_vpn_only, raw_nodes_by_sub={"sub-a": dummy_nodes}, mobile=True)
        idx_vomh_rej = g_vo_mh.lower().find("and,((network,udp),(dst-port,443)),reject")
        idx_vomh_yt = g_vo_mh.find("DOMAIN-SUFFIX,ytimg.com,")
        idx_vomh_ig = g_vo_mh.find("DOMAIN-SUFFIX,cdninstagram.com,")
        if idx_vomh_rej < 0 or idx_vomh_yt < 0 or idx_vomh_ig < 0 or idx_vomh_yt <= idx_vomh_rej or idx_vomh_ig <= idx_vomh_rej:
            print("[FAIL] Regression gate B12: vpn_only mihomo ytimg & cdninstagram must sit below QUIC REJECT", file=sys.stderr)
            ok = False
        if "ot.io.mi.com" not in g_dual_mh or "+.in-addr.arpa" not in g_dual_mh or "DOMAIN-SUFFIX,io.mi.com,VPN Авто" not in g_dual_mh or "IP-CIDR,224.0.0.0/4,DIRECT,no-resolve" not in g_dual_mh:
            print("[FAIL] Regression gate B12: dual mihomo missing Mi Home / in-addr.arpa / multicast DIRECT", file=sys.stderr)
            ok = False
    except Exception as gem_exc:
        print(f"[FAIL] Regression gate B12 (Gemini/Media) exception: {gem_exc}", file=sys.stderr)
        ok = False

    try:
        wl_clash_yaml = (
            "proxies:\n"
            '  - name: "🇩🇪 Германия, Extra"\n    type: vless\n    server: 198.51.100.10\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111111\n    tls: true\n    servername: de.example.com\n    reality-opts:\n      public-key: 2222222222222222222222222222222222222222222\n      short-id: ab12\n'
            '  - name: "🇳🇱 Нидерланды, Extra"\n    type: vless\n    server: 198.51.100.11\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111112\n    tls: true\n    servername: nl.example.com\n    reality-opts:\n      public-key: 2222222222222222222222222222222222222222222\n      short-id: ab13\n'
            '  - name: "🇷🇺 Москва, Россия"\n    type: vless\n    server: 198.51.100.12\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111113\n    tls: true\n    servername: ru.example.com\n    reality-opts:\n      public-key: 2222222222222222222222222222222222222222222\n      short-id: ab14\n'
            '  - name: "🇩🇪 Германия, Extra Whitelist2"\n    type: vless\n    server: 198.51.100.20\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111114\n    tls: true\n    servername: cdn-de.example.com\n    client-fingerprint: firefox\n    network: ws\n    alpn:\n    - h2\n    - http/1.1\n    ws-opts:\n      path: /ws-test\n      headers:\n        Host: front.example.com\n'
            '  - name: "🇳🇱 Нидерланды, Extra Whitelist2"\n    type: vless\n    server: 198.51.100.21\n    port: 443\n    uuid: 11111111-1111-1111-1111-111111111115\n    tls: true\n    servername: cdn-nl.example.com\n    client-fingerprint: firefox\n    network: ws\n    alpn:\n    - h2\n    - http/1.1\n    ws-opts:\n      path: /ws-test-2\n      headers:\n        Host: front2.example.com\n'
        )
        wl_parsed = mod.parse_clash_yaml_proxies(wl_clash_yaml)
        wl_entry = next((e for e in wl_parsed if "Германия, Extra Whitelist2" in str(e.get("name") or "")), {})
        if ((wl_entry.get("ws-opts") or {}).get("headers") or {}).get("Host") != "front.example.com" or wl_entry.get("alpn") != ["h2", "http/1.1"]:
            print("[FAIL] Regression gate B12: WS Domain-Fronting parser failed", file=sys.stderr)
            ok = False
        wl_sb_ob = mod.convert_entry_to_singbox(wl_entry, set())
        if not wl_sb_ob or ((wl_sb_ob.get("transport") or {}).get("headers") or {}).get("Host") != "front.example.com" or (wl_sb_ob.get("tls") or {}).get("alpn") != ["http/1.1"]:
            print("[FAIL] Regression gate B12: convert_entry_to_singbox WS ALPN/Host failed", file=sys.stderr)
            ok = False
        wl_sb_cfg = mod.build_singbox_config(dict(dummy_state, enabledDirections=["RU"]), wl_parsed, mobile=True)
        wl_outs = {o.get("tag"): o for o in (wl_sb_cfg.get("outbounds") or []) if isinstance(o, dict)}
        fast_list = (wl_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []
        res_list = (wl_outs.get("VPN Резерв Авто") or {}).get("outbounds") or []
        wl_auto_list = (wl_outs.get("VPN (БС) Авто") or {}).get("outbounds") or []
        auto_list = (wl_outs.get("VPN Авто") or {}).get("outbounds") or []
        chain_list = next(((o.get("outbounds") or []) for t, o in wl_outs.items() if t.startswith("VPN Авто → VPS")), [])
        bs_chain_list = next(((o.get("outbounds") or []) for t, o in wl_outs.items() if t.startswith("VPN (БС) Авто → VPS")), [])
        wl_world_opts = (wl_outs.get("Весь мир") or {}).get("outbounds") or []
        calls_list = (wl_outs.get("Звонки Авто") or {}).get("outbounds") or []
        ru_auto_grp = wl_outs.get("VPN Россия Авто") or wl_outs.get("VPN РФ Авто") or {}
        if any("Whitelist" in str(x) for x in fast_list + res_list) or len(wl_auto_list) != 2 or "VPN (БС) Авто" in auto_list or any("VPS (БС)" in str(x) for x in chain_list) or any("Whitelist" in str(x) for x in calls_list) or "VPN → VPS (БС) #1" not in bs_chain_list or "VPN (БС) Авто" not in wl_world_opts or not any(str(x).startswith("VPN (БС) Авто → VPS") for x in wl_world_opts):
            print("[FAIL] Regression gate B12: Whitelist2 isolation / presets failed", file=sys.stderr)
            ok = False
        if ru_auto_grp.get("tolerance") != 50 or "cian.site" not in mod.RU_DOMAINS or "servicepipe.tech" not in mod.RU_DOMAINS:
            print("[FAIL] Regression gate B12: RU_DOMAINS / VPN РФ Авто tolerance=50 missing", file=sys.stderr)
            ok = False
        if (
            mod.VK_AD_BLOCK_DOMAINS != []
            or not {"vk-apps.com", "mvk.com", "vkpay.com", "vkuserlive.net", "vkuserphoto.net", "vk.audio", "my.com"}.issubset(set(mod.RU_DOMAINS))
            or "sber.world" not in mod.RU_DOMAINS
            or "vtb-direct.com" not in mod.RU_DOMAINS
            or "tilda.cc" not in mod.RU_DOMAINS
            or "kinescope.io" not in mod.RU_DOMAINS
            or any(chk in mod.RU_DOMAINS for chk in ("ipify.org", "ifconfig.me", "checkip.amazonaws.com"))
            or "DOMAIN-SUFFIX,ad.mail.ru,REJECT" in g_dual_mh
            or "DOMAIN-SUFFIX,alt-ad.mail.ru,REJECT" in g_dual_mh
            or "DOMAIN-SUFFIX,vk-apps.com,Россия" not in g_dual_mh
            or "DOMAIN-SUFFIX,mvk.com,Россия" not in g_dual_mh
            or "DOMAIN-SUFFIX,my.com,Россия" not in g_dual_mh
            or "DOMAIN-SUFFIX,sber.world,Россия" not in g_dual_mh
            or any(isinstance(r, dict) and r.get("action") == "reject" and "ad.mail.ru" in (r.get("domain_suffix") or []) for r in (wl_sb_cfg.get("route") or {}).get("rules") or [])
        ):
            print("[FAIL] Regression gate B12: clean VK RU_DOMAINS / zero ad.mail.ru REJECT check failed", file=sys.stderr)
            ok = False

        mh_with_wl = mod.build_mihomo_config(dict(dummy_state, enabledDirections=["RU"]), raw_nodes_by_sub={"sub-a": wl_parsed}, mobile=True)
        mh_without_wl = mod.build_mihomo_config(dict(dummy_state, enabledDirections=["RU"]), raw_nodes_by_sub={"sub-a": dummy_nodes}, mobile=True)
        if "VPN (БС) Авто" not in mh_with_wl or "VPN (БС) Авто" in mh_without_wl:
            print("[FAIL] Regression gate B12: mihomo must emit VPN (БС) Авто iff whitelist nodes exist", file=sys.stderr)
            ok = False

        tr_yaml = (
            "proxies:\n"
            '  - name: "🇫🇮 Финляндия, Обход WL2"\n    type: trojan\n    server: 198.51.100.30\n    port: 443\n    password: trojan-secret\n    sni: cdn-fi.example.com\n    client-fingerprint: chrome\n    network: ws\n    alpn:\n    - h2\n    - http/1.1\n    ws-opts:\n      path: /tr-ws\n      headers:\n        Host: trojan-front.example.com\n'
        )
        tr_parsed = mod.parse_clash_yaml_proxies(tr_yaml)
        tr_ob = mod.convert_entry_to_singbox(tr_parsed[0], set()) if tr_parsed else None
        if not tr_ob or not mod.WHITELIST_NODE_RE.search(tr_parsed[0].get("name") or "") or ((tr_ob.get("transport") or {}).get("headers") or {}).get("Host") != "trojan-front.example.com" or (tr_ob.get("tls") or {}).get("alpn") != ["http/1.1"]:
            print("[FAIL] Regression gate B12: Trojan WS Domain-Fronting parser/converter failed", file=sys.stderr)
            ok = False

        wl_only_nodes = [n for n in wl_parsed if "Whitelist2" in str(n.get("name") or "")]
        wl_only_sb = mod.build_singbox_config(dict(dummy_state, enabledDirections=["RU"]), wl_only_nodes, mobile=True)
        wl_only_outs = {o.get("tag"): o for o in (wl_only_sb.get("outbounds") or []) if isinstance(o, dict)}
        if not (wl_only_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or not (wl_only_outs.get("VPN Резерв Авто") or {}).get("outbounds"):
            print("[FAIL] Regression gate B12: whitelist-only subscription empty auto pools", file=sys.stderr)
            ok = False
        wl_only_mh = mod.build_mihomo_config(dict(dummy_state, enabledDirections=["RU"]), raw_nodes_by_sub={"sub-a": wl_only_nodes}, mobile=True)
        if "VPN Быстрый Авто" not in wl_only_mh or "VPN (БС) Авто" not in wl_only_mh:
            print("[FAIL] Regression gate B12: whitelist-only mihomo missing expected fallback groups", file=sys.stderr)
            ok = False

        rr_nodes = [
            {"name": "🇩🇪 Германия [SubA]", "type": "vless", "server": "198.51.100.40", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇳🇱 Нидерланды [SubA]", "type": "vless", "server": "198.51.100.41", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇫🇮 Финляндия [SubA]", "type": "vless", "server": "198.51.100.42", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇸🇪 Швеция [SubA]", "type": "vless", "server": "198.51.100.43", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇯🇵 Япония [SubA]", "type": "vless", "server": "198.51.100.44", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇸🇬 Сингапур [SubA]", "type": "vless", "server": "198.51.100.45", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇫🇷 Франция [SubB]", "type": "vless", "server": "198.51.100.50", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇵🇱 Польша [SubB]", "type": "vless", "server": "198.51.100.51", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇨🇭 Швейцария [SubB]", "type": "vless", "server": "198.51.100.52", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇮🇹 Италия [SubB]", "type": "vless", "server": "198.51.100.53", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇧🇷 Бразилия [SubB]", "type": "vless", "server": "198.51.100.54", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇮🇳 Индия [SubB]", "type": "vless", "server": "198.51.100.55", "port": 443, "uuid": DUMMY_UUID},
        ]
        rr_sb = mod.build_singbox_config(dict(dummy_state, enabledDirections=["RU"]), rr_nodes, mobile=True)
        rr_outs = {o.get("tag"): o for o in (rr_sb.get("outbounds") or []) if isinstance(o, dict)}
        rr_fast = (rr_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []
        rr_res = (rr_outs.get("VPN Резерв Авто") or {}).get("outbounds") or []
        rr_calls = (rr_outs.get("Звонки Авто") or {}).get("outbounds") or []
        rr_chain_tags = next(((o.get("outbounds") or []) for t, o in rr_outs.items() if t.startswith("VPN Авто → VPS")), [])
        rr_chain_detours = [str((rr_outs.get(ct) or {}).get("detour") or "") for ct in rr_chain_tags]
        if (
            sum("[SubA]" in x for x in rr_fast) != 3 or sum("[SubB]" in x for x in rr_fast) != 3
            or sum("[SubA]" in x for x in rr_res) != 2 or sum("[SubB]" in x for x in rr_res) != 2
            or sum("[SubA]" in x for x in rr_calls) < 1 or sum("[SubB]" in x for x in rr_calls) < 1
            or not any("[SubA]" in d for d in rr_chain_detours) or not any("[SubB]" in d for d in rr_chain_detours)
        ):
            print("[FAIL] Regression gate B12: mobile multi-provider round-robin balancing failed", file=sys.stderr)
            ok = False

        rr_fb_nodes = [*rr_nodes, {"name": "🇩🇪 Германия Whitelist2 [SubA]", "type": "vless", "server": "198.51.100.60", "port": 443, "uuid": DUMMY_UUID}]
        rr_fb_state = {**dummy_state, "enabledDirections": ["RU"], "serverName": "edge.example.com", "selfSniEnabled": True, "sniFallbackEnabled": True, "sniFallbackDomain": "dl.google.com", "fallbackVisionPort": 8444}
        rr_fb_sb = mod.build_singbox_config(rr_fb_state, rr_fb_nodes, mobile=True, ios=True)
        rr_fb_outs = {o.get("tag"): o for o in (rr_fb_sb.get("outbounds") or []) if isinstance(o, dict)}
        _, rr_fb_chain_obj = next(((t, o) for t, o in rr_fb_outs.items() if t.startswith("VPN Авто → VPS")), ("", {}))
        rr_fb_chain_list = rr_fb_chain_obj.get("outbounds") or []
        rr_fb_fast0 = ((rr_fb_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or [None])[0]
        rr_fb_c1 = str((rr_fb_outs.get("VPN → VPS #1") or {}).get("detour") or "")
        rr_fb_sni1 = str((rr_fb_outs.get("VPN → VPS (SNI) #1") or {}).get("detour") or "")
        rr_fb_core_detours = [str((rr_fb_outs.get(t) or {}).get("detour") or "") for t in rr_fb_chain_list if not str(t).startswith("VPN → VPS (SNI)") and not str(t).startswith("VPN → VPS (БС)")]
        rr_fb_rs = (rr_fb_sb.get("route") or {}).get("rule_set") or []
        rr_fb_vps_rs = [rs for rs in rr_fb_rs if "edge.example.com" in str(rs.get("url") or "")]
        rr_fb_vps_rule = next((r for r in ((rr_fb_sb.get("route") or {}).get("rules") or []) if isinstance(r, dict) and "edge.example.com" in (r.get("domain") or [])), None)
        rr_fb_mh = mod.build_mihomo_config(rr_fb_state, raw_nodes_by_sub={"sub-a": rr_fb_nodes}, mobile=True)
        rr_fb_vps_acc = rr_fb_outs.get("VPS Доступ Авто") or {}
        rr_fb_mh_vps_acc = rr_fb_mh.split('  - name: "VPS Доступ Авто"\n', 1)[1].split("\n  - name: ", 1)[0] if '  - name: "VPS Доступ Авто"\n' in rr_fb_mh else ""
        if (
            len(rr_fb_chain_list) > 6 or "[SubA]" not in rr_fb_c1 or rr_fb_c1 == rr_fb_fast0 or rr_fb_sni1
            or not any("[SubA]" in d for d in rr_fb_core_detours) or not any("[SubB]" in d for d in rr_fb_core_detours)
            or (rr_fb_vps_rs and any(((rs.get("http_client") or {}).get("detour") != "VPS Доступ Авто") for rs in rr_fb_vps_rs))
            or not rr_fb_vps_rule or rr_fb_vps_rule.get("outbound") != "VPS Доступ Авто"
            or rr_fb_vps_acc.get("url") != "https://edge.example.com/" or "VPS" in (rr_fb_vps_acc.get("outbounds") or [])
            or "DOMAIN,edge.example.com,VPS Доступ Авто" not in rr_fb_mh or "https://edge.example.com/" not in rr_fb_mh_vps_acc or '      - "VPS"' in rr_fb_mh_vps_acc
        ):
            print("[FAIL] Regression gate B12: mobile primary-provider chain diversity or hairpin-free VPS Доступ Авто failed", file=sys.stderr)
            ok = False

        shared_ip_nodes = [
            {"name": "🇳🇱 Нидерланды", "type": "vless", "server": "198.51.100.1", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇫🇮 Финляндия", "type": "vless", "server": "198.51.100.1", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇸🇰 Словакия", "type": "vless", "server": "198.51.100.1", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇩🇪 Германия", "type": "vless", "server": "198.51.100.2", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇮🇹 Италия", "type": "vless", "server": "198.51.100.3", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇸🇪 Швеция", "type": "vless", "server": "198.51.100.4", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇩🇪 Германия Whitelist2", "type": "vless", "server": "198.51.100.9", "port": 443, "uuid": DUMMY_UUID},
        ]
        si_sb = mod.build_singbox_config(rr_fb_state, shared_ip_nodes, mobile=True, ios=True)
        si_outs = {o.get("tag"): o for o in (si_sb.get("outbounds") or []) if isinstance(o, dict)}
        si_fast = (si_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []
        si_fast_ips = [str((si_outs.get(t) or {}).get("server") or "") for t in si_fast]
        si_fast0_ip = si_fast_ips[0] if si_fast_ips else ""
        si_c_ips = [str((si_outs.get(str((si_outs.get(f"VPN → VPS #{idx}") or {}).get("detour") or "")) or {}).get("server") or "") for idx in (1, 2, 3, 4)]
        si_sni1_ip = str((si_outs.get(str((si_outs.get("VPN → VPS (SNI) #1") or {}).get("detour") or "")) or {}).get("server") or "")
        if not si_fast0_ip or set(si_fast_ips[:4]) != {"198.51.100.1", "198.51.100.2", "198.51.100.3", "198.51.100.4"} or len(set(si_c_ips)) != 4 or si_c_ips[0] == si_fast0_ip or si_sni1_ip:
            print("[FAIL] Regression gate B12: shared entry-IP diversification failed", file=sys.stderr)
            ok = False
    except Exception as wl_exc:
        print(f"[FAIL] Regression gate B12 (Whitelist2) exception: {wl_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b17_validation_and_torrents(mod) -> bool:
    """B17: Node validation, httpupgrade, Mihomo policy/lazy, Model 2 Torrents, EU priority, _dead_tcp, protos."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    hy_iso_nodes = [
        {"name": "🇩🇪⚡Германия", "type": "vless", "server": "198.51.100.31", "port": 443, "uuid": DUMMY_UUID, "network": "tcp"},
        {"name": "🇨🇭⚡Швейцария-1", "type": "vless", "server": "198.51.100.32", "port": 8443, "uuid": DUMMY_UUID, "network": "tcp"},
        {"name": "🇮🇹Италия Torrent", "type": "vless", "server": "198.51.100.33", "port": 8443, "uuid": DUMMY_UUID, "network": "tcp"},
        {"name": "🇨🇭🎮Швейцария GAMING", "type": "hysteria2", "server": "198.51.100.34", "port": 8449, "password": "pw", "sni": "edge.example.com"},
    ]
    hy_iso_state = {**_base_state(), "subscriptions": [{"id": "SUBHY", "name": "SubHY", "url": "https://sub-hy.example.com/api", "enabled": True}]}
    try:
        hy_sb_desk = mod.build_singbox_config(hy_iso_state, hy_iso_nodes, mobile=False)
        hy_sb_mob = mod.build_singbox_config(hy_iso_state, hy_iso_nodes, mobile=True, ios=True)
        hy_mh_mob = mod.build_mihomo_config(hy_iso_state, hy_iso_nodes, mobile=True)
        b17_bad_yaml = (
            "proxies:\n"
            f"  - {{ name: bad-port, type: vless, server: 198.51.100.51, port: 99999, uuid: {DUMMY_UUID} }}\n"
            f"  - {{ name: bad-id, type: vless, server: 198.51.100.52, port: 443, uuid: {DUMMY_UUID}, reality-opts: {{ public-key: bad, short-id: zzz }} }}\n"
            f'  - {{ name: "🇩🇪 Германия Upgrade", type: vless, server: 198.51.100.53, port: 443, uuid: {DUMMY_UUID}, tls: true, network: ws, ws-opts: {{ path: /ws, v2ray-http-upgrade: true, headers: {{ Host: cdn.example.com }} }} }}\n'
        )
        b17_parsed = mod.parse_clash_yaml_proxies(b17_bad_yaml)
        b17_sb = mod.build_singbox_config(hy_iso_state, b17_parsed, mobile=False)
        b17_sb_outs = [o for o in (b17_sb.get("outbounds") or []) if isinstance(o, dict)]
        b17_sb_servers = {str(o.get("server") or "") for o in b17_sb_outs}
        b17_up_out = next((o for o in b17_sb_outs if o.get("server") == "198.51.100.53"), {})
        if mod._parse_valid_port(99999) != 0 or mod._parse_valid_port(443) != 443 or mod._normalize_vless_flow("invalid-flow") != "" or "discord.com" in mod.WORLD_VOIP_DOMAINS or "198.51.100.51" in b17_sb_servers or "198.51.100.52" in b17_sb_servers or (b17_up_out.get("transport") or {}).get("type") != "httpupgrade":
            print("[FAIL] Regression gate B17: node validation / Discord web / httpupgrade check failed", file=sys.stderr)
            ok = False

        b17_mh_nodes = [{**e, "_supplementary_wl": True} for e in b17_parsed if isinstance(e, dict)]
        b17_mh = mod.build_mihomo_config(hy_iso_state, b17_mh_nodes, mobile=False)
        _, ns_lines = parse_mh_nameserver_policy(b17_mh)
        if "198.51.100.51" in b17_mh or "198.51.100.52" in b17_mh or "198.51.100.53" not in b17_mh or "v2ray-http-upgrade: true" not in b17_mh or "QUIC:" not in hy_mh_mob or "+.turn*.*" in hy_mh_mob or "lazy: true" not in hy_mh_mob or "lazy: false" not in hy_mh_mob or not ns_lines or len(ns_lines) != len(set(ns_lines)):
            print("[FAIL] Regression gate B17: Mihomo YAML invariant failed", file=sys.stderr)
            ok = False

        perf_desk_sb = mod.build_singbox_config({
            **hy_iso_state,
            "rules": [
                {"matchType": "DOMAIN-SUFFIX", "value": "one.example.ru", "target": "DIRECT"},
                {"matchType": "DOMAIN-SUFFIX", "value": "two.example.ru", "target": "DIRECT"},
                {"matchType": "DOMAIN-SUFFIX", "value": "three.example.az", "target": "🇦🇿 АЗ"},
            ],
            "games": [{"name": "Steam", "domains": ["steampowered.com", "roblox.com"]}],
        }, [*hy_iso_nodes, {"name": "🇨🇭⚪Швейцария (БС-1)☁️", "type": "vless", "server": "198.51.100.77", "port": 443, "uuid": DUMMY_UUID, "network": "ws", "tls": True, "servername": "cdn.example.com", "ws-opts": {"path": "/ws", "headers": {"Host": "f.example.com"}}}], mobile=False)
        perf_tun = next((ib for ib in (perf_desk_sb.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
        perf_outs = {o.get("tag"): o for o in (perf_desk_sb.get("outbounds") or []) if isinstance(o, dict)}
        perf_rules = (perf_desk_sb.get("route") or {}).get("rules") or []
        perf_sniff = next((r for r in perf_rules if isinstance(r, dict) and r.get("action") == "sniff"), {})
        perf_game_dom = next((r for r in perf_rules if isinstance(r, dict) and r.get("outbound") == "🎮 Игры" and "domain_suffix" in r), {})
        perf_coal_direct = next((r for r in perf_rules if isinstance(r, dict) and r.get("outbound") == "DIRECT" and "one.example.ru" in (r.get("domain_suffix") or [])), {})
        if (
            perf_tun.get("mtu") != 1500 or perf_sniff.get("timeout") != "50ms"
            or (perf_outs.get("VPN Авто") or {}).get("tolerance") != 40 or (perf_outs.get("Звонки Авто") or {}).get("tolerance") != 60
            or (perf_outs.get("VPN Игры Авто") or {}).get("idle_timeout") != "5m" or (perf_outs.get("VPN Игры Авто") or {}).get("interval") != "5m"
            or (perf_outs.get("VPN Игры Авто") or {}).get("tolerance") != 150 or (perf_outs.get("VPN Торренты Авто") or {}).get("idle_timeout") != "5m"
            or perf_outs.get("VPN (БС) Авто") is None or "VPN (БС) Авто" in ((perf_outs.get("VPN Авто") or {}).get("outbounds") or [])
            or "VPN (БС) Авто" not in ((perf_outs.get("🌍 Мир") or {}).get("outbounds") or [])
            or "steamgames.com" not in (perf_game_dom.get("domain_suffix") or []) or "roblox.com" not in (perf_game_dom.get("domain_suffix") or [])
            or "two.example.ru" not in (perf_coal_direct.get("domain_suffix") or [])
        ):
            print("[FAIL] Regression gate B17: desktop perf/hygiene invariants failed", file=sys.stderr)
            ok = False

        idx_tt = next((i for i, r in enumerate(perf_rules) if isinstance(r, dict) and r.get("outbound") == "🌍 Мир" and {"tiktokv.com", "tiktokcdn-eu.com"}.issubset(set(r.get("domain_suffix") or []))), -1)
        idx_ru_geo = next((i for i, r in enumerate(perf_rules) if isinstance(r, dict) and "geoip-ru" in (r.get("rule_set") or []) and not r.get("port")), -1)
        if "tiktokv.com" not in mod.GLOBAL_STREAMING_DOMAINS or "tiktokcdn-eu.com" not in mod.GLOBAL_STREAMING_DOMAINS or idx_tt < 0 or idx_ru_geo < 0 or idx_tt >= idx_ru_geo:
            print("[FAIL] Regression gate B17: TikTok CDN domains ordering invalid", file=sys.stderr)
            ok = False
        if not mod._DEPRIORITIZE_RAW_RE.search("DE P2P") or not mod._DEPRIORITIZE_RAW_RE.search("Турция Торрент") or not mod._DEPRIORITIZE_RAW_RE.search("DE EXTRA"):
            print("[FAIL] Regression gate B17: _DEPRIORITIZE_RAW_RE missing coverage", file=sys.stderr)
            ok = False

        for _lbl_s, _sb_s in (("desktop", hy_sb_desk), ("mobile", hy_sb_mob)):
            _outs = {o.get("tag"): o for o in (_sb_s.get("outbounds") or []) if isinstance(o, dict)}
            _tor_cat_tag = "🧲 Торренты" if _lbl_s == "desktop" else "Торренты"
            _tor_cat = _outs.get(_tor_cat_tag) or {}
            _tor_sel = _outs.get("VPN Торренты") or {}
            _tor_auto = _outs.get("VPN Торренты Авто") or {}
            _games_cat = _outs.get("🎮 Игры" if _lbl_s == "desktop" else "Игры") or {}
            _games_sel = _outs.get("VPN Игры") or {}
            _games_auto = _outs.get("VPN Игры Авто")
            _ru_sel = _outs.get("VPN РФ" if _lbl_s == "desktop" else "VPN Россия") or {}
            _rej_ob = _outs.get("REJECT") or {}
            _rules_m = (_sb_s.get("route") or {}).get("rules") or []
            _non_tor = ["🌍 Мир", "🎮 Игры", "🔔 Push", "🇷🇺 РФ", "⭐ Исключения"] if _lbl_s == "desktop" else ["Весь мир", "Игры", "Push", "Россия", "Другие правила"]
            if (
                _tor_cat.get("type") != "selector" or _tor_cat.get("outbounds") != ["VPN Торренты Авто", "VPN Торренты", "REJECT", "DIRECT"]
                or _tor_cat.get("default") != "VPN Торренты Авто" or _tor_sel.get("type") != "selector"
                or _tor_sel.get("default") != "🇮🇹Италия Torrent" or _tor_sel.get("outbounds") != ["🇮🇹Италия Torrent"]
                or _tor_auto.get("type") != "urltest" or "🇮🇹Италия Torrent" not in (_tor_auto.get("outbounds") or [])
                or _games_sel.get("type") != "selector" or _ru_sel.get("type") != "selector"
                or any(any(x in ((_outs.get(mg) or {}).get("outbounds") or []) for x in ("DIRECT", "VPN Авто", "VPN Игры Авто", "VPN Торренты Авто", "VPN РФ Авто", "VPN Россия Авто")) for mg in ("VPN Ручной", "VPN Игры", "VPN Торренты", "VPN РФ" if _lbl_s == "desktop" else "VPN Россия"))
                or any(any(t in ((_outs.get(ct) or {}).get("outbounds") or []) for t in ("VPN Торренты", "VPN Торренты Авто")) for ct in _non_tor)
                or (not (_games_auto is not None and _games_auto.get("type") == "urltest" and _games_cat.get("default") == "VPN Игры Авто" and "🇮🇹Италия Torrent" not in (_games_auto.get("outbounds") or [])) if _lbl_s == "desktop" else not (_games_auto is None and _games_cat.get("default") == "VPN Авто"))
                or _rej_ob.get("type") != "block"
                or {"protocol": ["bittorrent"], "outbound": _tor_cat_tag} not in _rules_m
                or not any(isinstance(r, dict) and {"router.bittorrent.com", "t-ru.org", "opentrackr.org"}.issubset(set(r.get("domain_suffix") or [])) and r.get("outbound") == _tor_cat_tag for r in _rules_m)
                or not any(isinstance(r, dict) and r.get("type") == "logical" and r.get("outbound") == _tor_cat_tag and any(isinstance(sr, dict) and "tracker.yandex.ru" in (sr.get("domain_suffix") or []) and sr.get("invert") is True for sr in (r.get("rules") or [])) for r in _rules_m)
                or {"port_range": ["6881:6999"], "outbound": _tor_cat_tag} not in _rules_m
                or {"port": [8621, 51413], "outbound": _tor_cat_tag} not in _rules_m
            ):
                print(f"[FAIL] Regression gate B17 ({_lbl_s}): Model 2 / 🧲 Торренты / pure manual / games_auto invalid", file=sys.stderr)
                ok = False
            for _rr in _rules_m:
                if isinstance(_rr, dict) and "domain" in _rr and "domain_suffix" in _rr:
                    print(f"[FAIL] Regression gate B17 ({_lbl_s}): route.rules entry combines domain and domain_suffix", file=sys.stderr)
                    ok = False

        b17_desk_rules = (hy_sb_desk.get("route") or {}).get("rules") or []
        b17_ios_rules = (hy_sb_mob.get("route") or {}).get("rules") or []
        b17_sb_android = mod.build_singbox_config(hy_iso_state, hy_iso_nodes, mobile=True, ios=False)
        b17_and_rules = (b17_sb_android.get("route") or {}).get("rules") or []
        if (
            not any(isinstance(r, dict) and {"qBittorrent", "Ace Link", "Stremio", "TorrServer"}.issubset(set(r.get("process_name") or [])) and r.get("outbound") == "🧲 Торренты" for r in b17_desk_rules)
            or not any(isinstance(r, dict) and bool(r.get("process_path_regex")) and r.get("outbound") == "🧲 Торренты" for r in b17_desk_rules)
            or any(isinstance(r, dict) and "package_name" in r for r in b17_desk_rules)
            or not any(isinstance(r, dict) and {"ru.yourok.torrserve", "com.delphicoder.flud", "org.proninyaroslav.libretorrent", "com.utorrent.client", "org.acestream.node"}.issubset(set(r.get("package_name") or [])) and r.get("outbound") == "Торренты" for r in b17_and_rules)
            or not any(isinstance(r, dict) and bool(r.get("package_name_regex")) and r.get("outbound") == "Торренты" for r in b17_and_rules)
            or any(isinstance(r, dict) and "process_name" in r for r in b17_and_rules)
            or any(isinstance(r, dict) and any(k in r for k in ("package_name", "package_name_regex", "process_name", "process_path_regex")) for r in b17_ios_rules)
        ):
            print("[FAIL] Regression gate B17: platform torrent process/package parity invalid", file=sys.stderr)
            ok = False

        b17_outs_by_tag = {o.get("tag"): o for o in (b17_sb.get("outbounds") or []) if isinstance(o, dict)}
        b17_tor_cat = b17_outs_by_tag.get("🧲 Торренты") or {}
        if (
            not mod.EXCLUDE_RE.search("⚠️ Подписка неактивна ⚠️")
            or "VPN Торренты" in b17_outs_by_tag or "VPN Торренты Авто" in b17_outs_by_tag
            or b17_tor_cat.get("outbounds") != ["REJECT", "DIRECT"] or b17_tor_cat.get("default") != "REJECT"
            or {"protocol": ["bittorrent"], "outbound": "🧲 Торренты"} not in ((b17_sb.get("route") or {}).get("rules") or [])
            or '  - name: "Торренты"' not in hy_mh_mob or '  - name: "VPN Торренты"' not in hy_mh_mob or '  - name: "VPN Торренты Авто"' not in hy_mh_mob
            or "PROCESS-NAME,ru.yourok.torrserve,Торренты" not in hy_mh_mob or "DOMAIN-SUFFIX,router.bittorrent.com,Торренты" not in hy_mh_mob
            or "DST-PORT,6881-6999,Торренты" not in hy_mh_mob or "tracker.yandex.ru" not in hy_mh_mob
            or '  - name: "🧲 Торренты"' not in b17_mh or '  - name: "VPN Торренты"' in b17_mh or '  - name: "VPN Торренты Авто"' in b17_mh
            or "PROCESS-NAME,qBittorrent,🧲 Торренты" not in b17_mh or "PROCESS-NAME,Ace Link,🧲 Торренты" not in b17_mh or "DST-PORT,6881-6999,🧲 Торренты" not in b17_mh
        ):
            print("[FAIL] Regression gate B17: zero-torrent fail-closed / Mihomo check failed", file=sys.stderr)
            ok = False

        for _b17_lbl, _b17_obj in (("b17-desk", hy_sb_desk), ("b17-ios", hy_sb_mob), ("b17-android", b17_sb_android), ("b17-zero-tor", b17_sb)):
            rc, err = run_singbox_check(_b17_obj, sb_bin)
            if rc != 0:
                print(f"[FAIL] Regression gate B17 sing-box check ({_b17_lbl}):\n{err}", file=sys.stderr)
                ok = False
        _b17_proto_nodes = [
            *hy_iso_nodes,
            {"name": "🇫🇮 TUIC Node", "type": "tuic", "server": "198.51.100.61", "port": 8445, "uuid": DUMMY_UUID, "password": "pw", "sni": "tuic.example.com"},
            {"name": "🇳🇱 SS Node", "type": "ss", "server": "198.51.100.62", "port": 8388, "cipher": "aes-256-gcm", "password": "pw"},
            {"name": "🇩🇪 VMess WS", "type": "vmess", "server": "198.51.100.63", "port": 443, "uuid": DUMMY_UUID, "tls": True, "servername": "vm.example.com", "network": "ws", "ws-opts": {"path": "/vm", "headers": {"Host": "vm-h.example.com"}}},
        ]
        _b17_proto_mh = mod.build_mihomo_config(hy_iso_state, _b17_proto_nodes, mobile=True, ios=True)
        for _b17_m_lbl, _b17_m_txt in (("b17-mh-desk", b17_mh), ("b17-mh-mob", hy_mh_mob), ("b17-mh-proto-ios", _b17_proto_mh)):
            rc, err = run_mihomo_check(_b17_m_txt, mh_bin, prefix=f"shytokryto_{_b17_m_lbl}_")
            if rc != 0:
                print(f"[FAIL] Regression gate B17 mihomo -t ({_b17_m_lbl}):\n{err}", file=sys.stderr)
                ok = False

        _core_nodes = [
            {"name": "🇫🇮 Финляндия", "type": "vless", "server": "198.51.100.21", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇩🇪 Германия", "type": "vless", "server": "198.51.100.22", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇳🇱 Нидерланды", "type": "vless", "server": "198.51.100.23", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇨🇭 Швейцария", "type": "vless", "server": "198.51.100.24", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇩🇪 Whitelist2", "type": "vless", "server": "198.51.100.25", "port": 443, "uuid": DUMMY_UUID, "network": "ws", "tls": True, "servername": "cdn.example.com", "ws-opts": {"path": "/ws", "headers": {"Host": "f.example.com"}}},
        ]
        _core_state = {**hy_iso_state, "sniFallbackEnabled": True, "sniFallbackDomain": "dl.google.com", "fallbackVisionPort": 8444}
        _core_sb = mod.build_singbox_config(_core_state, _core_nodes, mobile=True, ios=True)
        _core_outs = {o.get("tag"): o for o in (_core_sb.get("outbounds") or []) if isinstance(o, dict)}
        _core_calls = (_core_outs.get("Звонки Авто") or {}).get("outbounds") or []
        _core_c1 = str((_core_outs.get("VPN → VPS #1") or {}).get("detour") or "")
        _core_vpn_auto = (_core_outs.get("VPN Авто") or {}).get("outbounds") or []
        _core_world = (_core_outs.get("Весь мир") or {}).get("outbounds") or []
        if (
            len(_core_calls) != 5
            or not {"🇩🇪 Германия", "🇳🇱 Нидерланды", "🇨🇭 Швейцария", "🇫🇮 Финляндия", "VPS DE · Основной"}.issubset(set(_core_calls))
            or _core_calls[0] not in {"🇩🇪 Германия", "🇳🇱 Нидерланды", "🇨🇭 Швейцария"}
            or "🇩🇪 Whitelist2" in _core_calls or "VPS DE · Fallback SNI" in _core_calls
            or _core_c1 not in {"🇩🇪 Германия", "🇳🇱 Нидерланды", "🇨🇭 Швейцария"}
            or "VPN (БС) Авто" in _core_vpn_auto or "VPN (БС) Авто → VPS DE · Vision" not in _core_world or "VPN (БС) Авто" not in _core_world
        ):
            print("[FAIL] Regression gate B17: core DE/NL/CH priority / БС isolation failed", file=sys.stderr)
            ok = False

        _dead_nodes = [{**n, "_dead_tcp": (n["name"] == "🇩🇪 Германия")} for n in _core_nodes[:4]]
        _dead_sb = mod.build_singbox_config(_core_state, _dead_nodes, mobile=True, ios=True)
        _dead_outs = {o.get("tag"): o for o in (_dead_sb.get("outbounds") or []) if isinstance(o, dict)}
        _dead_fast = (_dead_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []
        _dead_calls = (_dead_outs.get("Звонки Авто") or {}).get("outbounds") or []
        _dead_c1 = str((_dead_outs.get("VPN → VPS #1") or {}).get("detour") or "")
        if len(_dead_fast) != 4 or _dead_fast[-1] != "🇩🇪 Германия" or _dead_c1 == "🇩🇪 Германия" or _dead_calls[0] == "🇩🇪 Германия":
            print("[FAIL] Regression gate B17: _dead_tcp demotion failed", file=sys.stderr)
            ok = False
        if mod.probe_nodes_tcp_liveness([{"name": "t", "type": "vless", "server": "198.51.100.10", "port": 443}]) != set():
            print("[FAIL] Regression gate B17: probe_nodes_tcp_liveness must skip RFC 5737", file=sys.stderr)
            ok = False
    except Exception as b17_exc:
        print(f"[FAIL] Regression gate B17 exception: {b17_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b18_defaults_and_limits(mod) -> bool:
    """B18: Push CNAMEs, RU/AZ domains, XHTTP, degraded REJECT, iOS <=14 cap, Remnawave stub."""
    ok = True
    mh_bin = find_mihomo()
    subgen_txt = SUBGEN_SRC.read_text(encoding="utf-8")
    rs_txt = (SUBGEN_SRC.parent.parent / "cli" / "rules_sync.py").read_text(encoding="utf-8")
    try:
        for _cn in ("courier-push-apple.com.akadns.net", "itunes-apple.com.akadns.net", "bag.itunes.g.aaplimg.com", "mobile-gtalk.l.google.com", "mtalk.l.google.com"):
            if _cn not in mod.PUSH_DOMAINS or _cn not in subgen_txt:
                print(f"[FAIL] Regression gate B18: Push CNAME '{_cn}' missing", file=sys.stderr)
                ok = False
        for _rd in ("avito.st", "avito.pro", "qrator.net", "ddos-guard.net", "yandex", "samokat.tech", "dodopizza.info", "maxim.taxi", "drivee.com", "whoosh.bike"):
            if _rd not in mod.RU_DOMAINS:
                print(f"[FAIL] Regression gate B18: RU domain '{_rd}' missing", file=sys.stderr)
                ok = False
        if "az" not in mod.AZ_DOMAINS or any(d.endswith(".az") and d != "az" for d in mod.AZ_DOMAINS):
            print("[FAIL] Regression gate B18: AZ_DOMAINS must keep 'az' without shadowed *.az suffixes", file=sys.stderr)
            ok = False
        for _azd in ("birmarket.az", "ozio.az", "arazmarket.az"):
            if _azd not in rs_txt:
                print(f"[FAIL] Regression gate B18: AZ domain '{_azd}' missing from rules_sync.py", file=sys.stderr)
                ok = False

        base_st = _base_state()
        b18_nodes_45 = [{"name": f"🇩🇪 DE Node {i}", "type": "vless", "server": f"198.51.100.{10 + (i % 180)}", "port": 443 + i, "uuid": DUMMY_UUID} for i in range(45)]
        mh_xhttp = mod.build_mihomo_config({**base_st, "transport": "xhttp"}, b18_nodes_45[:4], mobile=False)
        mh_deg_vo = mod.build_mihomo_config({**base_st, "routingMode": "vpn_only"}, raw_nodes_by_sub={"sub-a": []}, mobile=False, degraded_no_nodes=True)
        mh_ios_45 = mod.build_mihomo_config(base_st, b18_nodes_45, mobile=True, ios=True)
        idx_deg_match = mh_deg_vo.find("  - MATCH,REJECT\n")
        idx_deg_b2 = mh_deg_vo.find("# === BLOCK 2:")
        ios45_px_section = mh_ios_45.split("proxies:\n", 1)[-1].split("\nproxy-groups:", 1)[0]
        ios45_comm_cnt = sum(1 for _ln in ios45_px_section.splitlines() if _ln.startswith("  - name: ") and not _ln.startswith('  - name: "VPS') and "→ VPS" not in _ln)
        if "network: xhttp" not in mh_xhttp or idx_deg_match < 0 or idx_deg_b2 < 0 or idx_deg_match > idx_deg_b2 or ios45_comm_cnt > 14 or ios45_comm_cnt == 0:
            print(f"[FAIL] Regression gate B18: xhttp / degraded MATCH,REJECT / iOS <=14 cap failed (comm={ios45_comm_cnt})", file=sys.stderr)
            ok = False
        for _lbl, _yaml in (("b18-xhttp", mh_xhttp), ("b18-deg-vo", mh_deg_vo), ("b18-ios45", mh_ios_45)):
            rc, err = run_mihomo_check(_yaml, mh_bin, prefix=f"shytokryto_{_lbl}_")
            if rc != 0:
                print(f"[FAIL] Regression gate B18 mihomo -t ({_lbl}):\n{err}", file=sys.stderr)
                ok = False
        if not mod.EXCLUDE_RE.search("Данное приложение не поддерживается") or not mod._is_excluded_sub_node({"name": "DE", "type": "vless", "server": "198.51.100.10", "port": 443, "uuid": "00000000-0000-0000-0000-000000000000"}):
            print("[FAIL] Regression gate B18: Remnawave stub filter failed", file=sys.stderr)
            ok = False
    except Exception as b18_exc:
        print(f"[FAIL] Regression gate B18 exception: {b18_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b19_gaming_and_caddy_titles(mod) -> bool:
    """B19: Online Gaming Netcode, top-down БС order, Pure-IPv4 first in mihomo-ios, Caddy titles."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    try:
        g_base_state = {
            **_base_state(),
            "games": [
                {"name": "MLBB", "domains": ["mobilelegends.com", "moonton.com", "youngjoygame.com", "mlbb.com"]},
                {"name": "Roblox", "domains": ["roblox.com", "rbxcdn.com", "rbxinfra.net"]},
            ],
        }
        g_nodes = [
            {"name": "🇩🇪 Hostname Node", "type": "vless", "server": "de.node.example.com", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇳🇱 PureIP Node", "type": "vless", "server": "198.51.100.33", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇫🇮 БС #1", "type": "vless", "server": "198.51.100.34", "port": 443, "uuid": DUMMY_UUID, "network": "ws", "tls": True, "servername": "cdn.example.com", "ws-opts": {"path": "/ws", "headers": {"Host": "bs.example.com"}}},
        ]
        for gm_mode, gm_st in (
            ("direct", {**g_base_state, "defaults": {"world": "VPN Авто → VPS", "ru": "DIRECT", "games": "DIRECT"}}),
            ("vpn", {**g_base_state, "defaults": {"world": "VPN Авто → VPS", "ru": "DIRECT", "games": "VPN Игры"}}),
        ):
            for gm_plat, gm_mob, gm_ios in (("desktop", False, False), ("android", True, False), ("ios", True, True)):
                sb_g = mod.build_singbox_config(gm_st, g_nodes, mobile=gm_mob, ios=gm_ios)
                sb_g_rules = (sb_g.get("route") or {}).get("rules") or []
                sb_g_dns = (sb_g.get("dns") or {}).get("rules") or []
                gm_tag = "🎮 Игры" if not gm_mob else "Игры"
                idx_stun = next((i for i, r in enumerate(sb_g_rules) if isinstance(r, dict) and r.get("protocol") == ["stun", "dtls"]), -1)
                idx_quic = next((i for i, r in enumerate(sb_g_rules) if isinstance(r, dict) and r.get("protocol") == ["quic"]), -1)
                idx_g_dom = next((i for i, r in enumerate(sb_g_rules) if isinstance(r, dict) and r.get("outbound") == gm_tag and "mlbb.io" in (r.get("domain_suffix") or [])), -1)
                idx_g_udp = next((i for i, r in enumerate(sb_g_rules) if isinstance(r, dict) and r.get("outbound") == gm_tag and r.get("network") == ["udp"] and "30000:31000" in (r.get("port_range") or [])), -1)
                idx_g_udp_s = next((i for i, r in enumerate(sb_g_rules) if isinstance(r, dict) and r.get("outbound") == gm_tag and r.get("network") == ["udp"] and 9339 in (r.get("port") or [])), -1)
                idx_g_tcp_s = next((i for i, r in enumerate(sb_g_rules) if isinstance(r, dict) and r.get("outbound") == gm_tag and r.get("network") == ["tcp"] and 9443 in (r.get("port") or [])), -1)
                g_doms = sb_g_rules[idx_g_dom].get("domain_suffix") if idx_g_dom >= 0 else []
                udp_ranges = sb_g_rules[idx_g_udp].get("port_range") if idx_g_udp >= 0 else []
                udp_singles = sb_g_rules[idx_g_udp_s].get("port") if idx_g_udp_s >= 0 else []
                sniff_g = next((r for r in sb_g_rules if isinstance(r, dict) and r.get("action") == "sniff"), {})
                if (
                    idx_g_dom < 0 or idx_g_udp < 0 or idx_g_udp_s < 0 or idx_g_tcp_s < 0 or idx_stun < 0 or idx_quic < 0
                    or idx_g_dom >= idx_stun or idx_g_udp >= idx_stun or idx_stun >= idx_quic
                    or "mtgames.com" not in g_doms or "mobilelegends.net" not in g_doms or "montoon.com" not in g_doms
                    or "byteoversea.com" in g_doms or "akamaized.net" in g_doms
                    or "4001:4009" not in udp_ranges or "5000:5059" not in udp_ranges or "5062:5241" not in udp_ranges or "5244:5348" not in udp_ranges or "5350:5700" not in udp_ranges
                    or "7000:7881" not in udp_ranges or "7883:8010" not in udp_ranges or "9000:9010" not in udp_ranges or "27000:27250" not in udp_ranges
                    or 9992 not in udp_singles or 10003 not in udp_singles
                    or sniff_g.get("timeout") != "50ms" or sniff_g.get("invert") is not True
                ):
                    print(f"[FAIL] Regression gate B19 sing-box gaming ({gm_mode}/{gm_plat}) invalid", file=sys.stderr)
                    ok = False
                for _rng in udp_ranges:
                    _p0, _p1 = (int(x) for x in _rng.split(":"))
                    if _p0 <= 5060 <= _p1 or _p0 <= 5242 <= _p1 or _p0 <= 5349 <= _p1 or _p0 <= 6881 <= _p1 or _p0 <= 7882 <= _p1:
                        print(f"[FAIL] Regression gate B19: GAME_UDP_PORT_RANGES_SB overlapped protected port in {_rng}", file=sys.stderr)
                        ok = False
                has_android_pkg = any(isinstance(r, dict) and "com.mobile.legends" in (r.get("package_name") or []) for r in sb_g_rules)
                has_desk_proc = any(isinstance(r, dict) and "steam_osx" in (r.get("process_name") or []) for r in sb_g_rules)
                if (gm_mob and not gm_ios and not has_android_pkg) or ((not gm_mob or gm_ios) and has_android_pkg) or (not gm_mob and not has_desk_proc) or (gm_mob and has_desk_proc):
                    print(f"[FAIL] Regression gate B19: platform game pkg/proc parity failed ({gm_plat})", file=sys.stderr)
                    ok = False
                has_local_g = any(isinstance(r, dict) and r.get("server") == "dns-local" and "mobilelegends.com" in (r.get("domain_suffix") or []) for r in sb_g_dns)
                has_rethink_g = any(isinstance(r, dict) and r.get("server") == "dns-rethink" and any("mobilelegends.com" in (sr.get("domain_suffix") or []) for sr in dns_rule_iter_leaf(r)) for r in sb_g_dns)
                if (gm_mode == "direct" and (not has_local_g or has_rethink_g)) or (gm_mode == "vpn" and (has_local_g or not has_rethink_g)):
                    print(f"[FAIL] Regression gate B19: Real-IP game DNS parity failed ({gm_mode}/{gm_plat})", file=sys.stderr)
                    ok = False
                rc, err = run_singbox_check(sb_g, sb_bin)
                if rc != 0:
                    print(f"[FAIL] Regression gate B19 sing-box check ({gm_mode}/{gm_plat}):\n{err}", file=sys.stderr)
                    ok = False

            mh_g_ios = mod.build_mihomo_config(gm_st, g_nodes, mobile=True, ios=True)
            mh_g_and = mod.build_mihomo_config(gm_st, g_nodes, mobile=True, ios=False)
            for _m_lbl, _m_txt, _m_ios in (("ios", mh_g_ios, True), ("android", mh_g_and, False)):
                _fk_blk = _m_txt.split("fake-ip-filter:", 1)[1].split("default-nameserver:", 1)[0]
                _pol_map19, _ = parse_mh_nameserver_policy(_m_txt)
                _mlbb_pol19 = _pol_map19.get("+.mobilelegends.com", "")
                _idx_m_b2c2 = _m_txt.find("# === BLOCK 2C2: GAMES")
                _idx_m_q443 = _m_txt.find("- AND,((NETWORK,udp),(DST-PORT,443)),REJECT")
                _idx_m_30000 = _m_txt.find("30000-31000")
                _skip_dom = _m_txt.split("skip-domain:", 1)[1].split("skip-dst-address:", 1)[0]
                if (
                    '"+.mobilelegends.com"' not in _fk_blk or '"+.mlbb.io"' not in _fk_blk or '"+.montoon.com"' not in _fk_blk
                    or "+.mobilelegends.com" in _skip_dom or "ports: [80, 8080, 8880]" not in _m_txt
                    or "4001-4009" not in _m_txt or "5350-5700" not in _m_txt or "7000-7881" not in _m_txt or "7883-8010" not in _m_txt or "9443" not in _m_txt
                    or (gm_mode == "direct" and ("system" not in _mlbb_pol19 or "freedns.controld.com/p0" not in _mlbb_pol19))
                    or (gm_mode == "vpn" and "+.mobilelegends.com" in _pol_map19)
                    or not (0 <= _idx_m_b2c2 < _idx_m_30000 < _idx_m_q443)
                    or ("PROCESS-NAME,com.mobile.legends,Игры" in _m_txt) == _m_ios
                    or "DST-PORT,5060" in _m_txt or ("DST-PORT,5242" in _m_txt and "AND,((NETWORK,udp),(DST-PORT,5242)),Игры" in _m_txt)
                ):
                    print(f"[FAIL] Regression gate B19 mihomo ({gm_mode}/{_m_lbl}) gaming invariants failed", file=sys.stderr)
                    ok = False

            ios_fast_blk = mh_g_ios.split('  - name: "VPN Быстрый Авто"\n', 1)[1].split("  - name: ", 1)[0]
            ios_first_px = next((_ln.strip() for _ln in ios_fast_blk.split("    proxies:\n", 1)[1].splitlines() if _ln.strip().startswith("- ")), "")
            if "PureIP Node" not in ios_first_px or "support-x25519mlkem768: true" not in mh_g_ios or "support-x25519mlkem768: true" not in mh_g_and:
                print("[FAIL] Regression gate B19: PureIP priority or support-x25519mlkem768 missing", file=sys.stderr)
                ok = False

            mh_g_desk = mod.build_mihomo_config(gm_st, g_nodes, mobile=False, ios=False)
            sb_g_desk = mod.build_singbox_config(gm_st, g_nodes, mobile=False, ios=False)
            sb_desk_world = ({o.get("tag"): o for o in (sb_g_desk.get("outbounds") or []) if isinstance(o, dict)}.get("🌍 Мир") or {}).get("outbounds") or []
            mh_desk_world = mh_g_desk.split('  - name: "🌍 Мир"', 1)[1].split("  - name: ", 1)[0]
            if "VPN (БС) Авто → VPS" not in mh_desk_world or "VPN (БС) Авто" not in mh_desk_world or "VPN (БС) Авто → VPS" not in sb_desk_world or "VPN (БС) Авто" not in sb_desk_world:
                print("[FAIL] Regression gate B19: desktop БС presets missing from Мир", file=sys.stderr)
                ok = False

            w1 = mh_g_ios.find('      - "VPN Авто → VPS')
            w2 = mh_g_ios.find('      - "VPN (БС) Авто → VPS')
            w3 = mh_g_ios.find('      - "VPN Авто"\n')
            w4 = mh_g_ios.find('      - "VPN (БС) Авто"\n')
            if not (0 <= w1 < w2 < w3 < w4):
                print("[FAIL] Regression gate B19: mobile World top-down order invalid", file=sys.stderr)
                ok = False
            rc, err = run_mihomo_check(mh_g_ios, mh_bin, prefix="shytokryto_b19_")
            if rc != 0:
                print(f"[FAIL] Regression gate B19 mihomo -t:\n{err}", file=sys.stderr)
                ok = False

        with tempfile.TemporaryDirectory(prefix="shytokryto_caddy_t_") as td_c:
            tcp = pathlib.Path(td_c)
            (tcp / "Caddyfile").write_text('example.com {\n\theader @sub profile-title "shytokryto"\n}\n', encoding="utf-8")
            (tcp / "profiles").mkdir()
            (tcp / "profiles" / "inst__p1.json").write_text(json.dumps({"id": "p1", "profileName": "Вега", "subToken": "tokvega123"}), encoding="utf-8")
            mod.sync_caddy_profile_titles(caddy_path=str(tcp / "Caddyfile"), titles_path=str(tcp / "shytokryto-titles.caddy"), profiles_dir=str(tcp / "profiles"), main_cfg=str(tcp / "missing.json"))
            titles_out = (tcp / "shytokryto-titles.caddy").read_text(encoding="utf-8")
            if "@title_" not in titles_out or "path /sub-tokvega123/*" not in titles_out or '>profile-title "shytokryto-vega"' not in titles_out:
                print(f"[FAIL] Regression gate B19: sync_caddy_profile_titles invalid:\n{titles_out}", file=sys.stderr)
                ok = False
    except Exception as b19_exc:
        print(f"[FAIL] Regression gate B19 exception: {b19_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b20_dzen_parity(mod) -> bool:
    """B20: Dzen Android & Real-IP DNS parity across sing-box & mihomo."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    try:
        dz_nodes = [
            {"name": "🇳🇱 Fast EU", "type": "vless", "server": "198.51.100.41", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇷🇺 Moscow", "type": "vless", "server": "198.51.100.42", "port": 443, "uuid": DUMMY_UUID},
        ]
        dz_base = {**_base_state(), "forbidDirectByDirection": {"RU": False}, "subscriptions": [{"id": "SUB1", "name": "Sub1", "url": "https://sub-d.example.com/api", "enabled": True}]}
        for dz_mode, dz_ru in (("direct", "DIRECT"), ("vpn", "VPN РФ Авто")):
            dz_st = {**dz_base, "defaults": {"world": "VPN Авто → VPS", "ru": dz_ru}}
            dz_sb = mod.build_singbox_config(dz_st, dz_nodes, mobile=True, ios=False)
            dz_sb_ios = mod.build_singbox_config(dz_st, dz_nodes, mobile=True, ios=True)
            dz_sb_rules = (dz_sb.get("route") or {}).get("rules") or []
            dz_sb_dns = (dz_sb.get("dns") or {}).get("rules") or []
            idx_sb_quic = next((i for i, r in enumerate(dz_sb_rules) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
            idx_sb_dz_pkg = next((i for i, r in enumerate(dz_sb_rules) if isinstance(r, dict) and "ru.zen.android" in (r.get("package_name") or []) and "com.yandex.zen" in (r.get("package_name") or [])), -1)
            idx_sb_dz_dom = next((i for i, r in enumerate(dz_sb_rules) if isinstance(r, dict) and "dzen.ru" in (r.get("domain_suffix") or [])), -1)
            idx_sb_ru_blk = next((i for i, r in enumerate(dz_sb_rules) if isinstance(r, dict) and ("ru-blocked" in (r.get("rule_set") or []) or "4pda.ru" in (r.get("domain_suffix") or []))), -1)
            has_mradx = any(isinstance(r, dict) and "mradx.net" in (r.get("domain_suffix") or []) for r in dz_sb_rules)
            dz_dns_loc = any(isinstance(r, dict) and r.get("server") == "dns-local" and "dzen.ru" in (r.get("domain_suffix") or []) for r in dz_sb_dns)
            dz_dns_doh = any(isinstance(r, dict) and r.get("server") == "dns-rethink" and any("dzen.ru" in (sr.get("domain_suffix") or []) for sr in dns_rule_iter_leaf(r)) for r in dz_sb_dns)
            dz_mh_and = mod.build_mihomo_config(dz_st, dz_nodes, mobile=True, ios=False)
            dz_mh_ios = mod.build_mihomo_config(dz_st, dz_nodes, mobile=True, ios=True)
            dz_fk = dz_mh_and.split("fake-ip-filter:", 1)[1].split("default-nameserver:", 1)[0]
            dz_pol_map, _ = parse_mh_nameserver_policy(dz_mh_and)
            dz_dir_ns = get_mh_direct_nameserver(dz_mh_and)
            dz_pol_val = dz_pol_map.get("+.dzen.ru", "")
            idx_mh_quic = dz_mh_and.find("- AND,((NETWORK,udp),(DST-PORT,443)),REJECT")
            idx_mh_dz_pkg = dz_mh_and.find("- PROCESS-NAME,ru.zen.android,")
            idx_mh_dz_dom = dz_mh_and.find("- DOMAIN-SUFFIX,dzen.ru,")
            idx_mh_ru_blk = next((i for i in (dz_mh_and.find("- RULE-SET,ru-blocked,"), dz_mh_and.find("- DOMAIN-SUFFIX,4pda.ru,")) if i >= 0), -1)
            if (
                (dz_sb.get("route") or {}).get("find_process") is not True or "find_process" in (dz_sb_ios.get("route") or {})
                or not (0 <= idx_sb_quic < idx_sb_dz_pkg < idx_sb_ru_blk) or not (0 <= idx_sb_quic < idx_sb_dz_dom < idx_sb_ru_blk)
                or not has_mradx
                or (dz_mode == "direct" and (not dz_dns_loc or dz_dns_doh)) or (dz_mode == "vpn" and (dz_dns_loc or not dz_dns_doh))
                or not (0 <= idx_mh_quic < idx_mh_dz_pkg < idx_mh_ru_blk) or not (0 <= idx_mh_quic < idx_mh_dz_dom < idx_mh_ru_blk)
                or "PROCESS-NAME,com.yandex.zen" not in dz_mh_and or "DOMAIN-SUFFIX,mradx.net" not in dz_mh_and
                or '"+.dzen.ru"' not in dz_fk or dz_pol_map.get("+.local") != "system"
                or (dz_mode == "direct" and ("system" not in dz_pol_val or "freedns.controld.com/p0" not in dz_pol_val or "system" not in dz_dir_ns or "freedns.controld.com/p0" not in dz_dir_ns))
                or (dz_mode == "vpn" and "+.dzen.ru" in dz_pol_map)
            ):
                print(f"[FAIL] Regression gate B20: Dzen Android / Real-IP / find_process invariants failed ({dz_mode})", file=sys.stderr)
                ok = False
            rc, err = run_singbox_check(dz_sb, sb_bin)
            if rc != 0:
                print(f"[FAIL] Regression gate B20 sing-box check (Dzen/{dz_mode}):\n{err}", file=sys.stderr)
                ok = False
            for _dz_m_lbl, _dz_m_cfg in (("android", dz_mh_and), ("ios", dz_mh_ios)):
                rc_m, err_m = run_mihomo_check(_dz_m_cfg, mh_bin, prefix=f"shytokryto_dz_{dz_mode}_{_dz_m_lbl}_")
                if rc_m != 0:
                    print(f"[FAIL] Regression gate B20 mihomo -t (Dzen/{dz_mode}/{_dz_m_lbl}):\n{err_m}", file=sys.stderr)
                    ok = False
    except Exception as b20_exc:
        print(f"[FAIL] Regression gate B20 exception: {b20_exc}", file=sys.stderr)
        ok = False
    return ok


def _make_b21_nodes() -> tuple[dict, dict]:
    nodes = {
        "SUBA": [{"name": f"🇩🇪 FastA #{i}", "type": "vless", "server": f"198.51.100.{10 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(18)] + [
            {"name": "🇹🇷 Турция (БС-3)", "type": "vless", "server": "198.51.100.81", "port": 9443, "uuid": DUMMY_UUID, "tls": "true", "servername": "x.example.com", "network": "xhttp", "reality-opts": {"public-key": DUMMY_PUB, "short-id": "a1b2"}, "xhttp-opts": {"mode": "stream-one", "path": "/api/w", "x-padding-bytes": "50-150"}, "_supplementary_wl": True},
            {"name": "🇹🇷 Турция (БС-4)", "type": "vless", "server": "198.51.100.82", "port": 8443, "uuid": DUMMY_UUID, "tls": "true", "servername": "x.example.com", "network": "xhttp", "reality-opts": {"public-key": DUMMY_PUB, "short-id": "a1b2"}, "xhttp-opts": {"mode": "stream-one", "path": "/api/w", "x-padding-bytes": "50-150"}, "_supplementary_wl": True},
            {"name": "🇨🇭 Швейцария (БС-1)", "type": "vless", "server": "198.51.100.83", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "tls-fragment": "true", "servername": "198.51.100.83", "skip-cert-verify": "true", "network": "ws", "ws-opts": {"path": "/ws", "headers": {"Host": "f1.example.com"}}, "_supplementary_wl": True},
            {"name": "🇨🇭 Швейцария (БС-2)", "type": "vless", "server": "198.51.100.84", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "tls-fragment": "true", "servername": "198.51.100.84", "skip-cert-verify": "true", "network": "ws", "ws-opts": {"path": "/ws", "headers": {"Host": "f2.example.com"}}, "_supplementary_wl": True},
        ],
        "SUBB": [{"name": f"🇳🇱 FastB #{i}", "type": "vless", "server": f"198.51.100.{40 + i}", "port": 443, "uuid": DUMMY_UUID} for i in range(17)] + [
            {"name": "🇩🇪 Германия Whitelist2", "type": "vless", "server": "198.51.100.90", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "cdn.example.com", "network": "ws", "ws-opts": {"path": "/wl1", "headers": {"Host": "h1.example.com"}}, "_dead_tcp": True},
            {"name": "🇳🇱 Нидерланды Whitelist2", "type": "vless", "server": "198.51.100.90", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "cdn.example.com", "network": "ws", "ws-opts": {"path": "/wl2", "headers": {"Host": "h2.example.com"}}, "_dead_tcp": True},
            {"name": "🇫🇮 Финляндия Whitelist2", "type": "vless", "server": "198.51.100.90", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "cdn.example.com", "network": "ws", "ws-opts": {"path": "/wl3", "headers": {"Host": "h3.example.com"}}, "_dead_tcp": True},
            {"name": "🇱🇹 Литва Whitelist2", "type": "vless", "server": "198.51.100.90", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "cdn.example.com", "network": "ws", "ws-opts": {"path": "/wl4", "headers": {"Host": "h4.example.com"}}},
            {"name": "🇸🇪 Швеция Whitelist2", "type": "vless", "server": "198.51.100.90", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "cdn.example.com", "network": "ws", "ws-opts": {"path": "/wl5", "headers": {"Host": "h5.example.com"}}},
        ],
    }
    return _base_state(), nodes


def gate_b21_whitelist_resilience(mod) -> bool:
    """B21: БС Resilience (XHTTP + splithttp URI, 5 iOS slots <=14 proxies, alive-before-dead, dns-bs, WS 101 probe)."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    try:
        uri_xh = (
            "vless://00000000-0000-4000-8000-000000000077@198.51.100.77:9443"
            "?type=xhttp&security=reality&sni=x.example.com&pbk=" + urllib.parse.quote(DUMMY_PUB) + "&sid=a1b2"
            "&mode=stream-one&path=%2Fapi%2Fxh&extra=%7B%22xPaddingBytes%22%3A%2250-150%22%2C%22noGRPCHeader%22%3Atrue%7D"
            "#%F0%9F%87%B9%F0%9F%87%B7%20Turkey%20%D0%91%D0%A1-3\n"
            "vless://00000000-0000-4000-8000-000000000078@198.51.100.78:8443"
            "?type=splithttp&security=reality&sni=y.example.com&pbk=" + urllib.parse.quote(DUMMY_PUB) + "&sid=a1b2"
            "&mode=auto&path=%2Fsplit#split-test"
        )
        parsed_xh = mod.parse_uri_lines(uri_xh)
        if len(parsed_xh) != 2 or parsed_xh[0].get("network") != "xhttp" or (parsed_xh[0].get("xhttp-opts") or {}).get("mode") != "stream-one" or (parsed_xh[0].get("xhttp-opts") or {}).get("x-padding-bytes") != "50-150" or (parsed_xh[0].get("xhttp-opts") or {}).get("no-grpc-header") is not True or parsed_xh[1].get("network") != "xhttp":
            print("[FAIL] Regression gate B21: parse_uri_lines XHTTP/splithttp failed", file=sys.stderr)
            ok = False

        b21_state, b21_nodes = _make_b21_nodes()
        mh_ios = mod.build_mihomo_config(b21_state, b21_nodes, mobile=True, ios=True)
        px_sec = mh_ios.split("proxies:\n", 1)[-1].split("\nproxy-groups:", 1)[0]
        comm_cnt = sum(1 for _ln in px_sec.splitlines() if _ln.startswith("  - name: ") and not _ln.startswith('  - name: "VPS') and "→ VPS" not in _ln)
        bs_blk = mh_ios.split('  - name: "VPN (БС) Авто"\n', 1)[1].split("  - name: ", 1)[0]
        bs_items = [_ln.strip()[2:].strip().strip('"') for _ln in bs_blk.split("    proxies:\n", 1)[1].split("    url:", 1)[0].splitlines() if _ln.strip().startswith("- ") and _ln.strip() != "- REJECT"]
        auto_blk = mh_ios.split('  - name: "VPN Авто"\n', 1)[1].split("  - name: ", 1)[0]
        idx_bs3 = next((i for i, x in enumerate(bs_items) if "БС-3" in x), -1)
        idx_bs1 = next((i for i, x in enumerate(bs_items) if "БС-1" in x), -1)
        idx_lt = next((i for i, x in enumerate(bs_items) if "Литва" in x), -1)
        if comm_cnt > 14 or len(bs_items) != 5 or idx_bs3 < 0 or idx_lt < 0 or (idx_bs1 >= 0 and idx_bs3 > idx_bs1) or any("Германия Whitelist2" in x for x in bs_items) or "interval: 25" not in auto_blk or "timeout: 3000" not in auto_blk or "type: fallback" not in bs_blk or "max-failed-times: 1" not in bs_blk or "timeout: 3000" not in bs_blk:
            print(f"[FAIL] Regression gate B21 mihomo-ios БС cap/priority failed: comm={comm_cnt}, bs={bs_items}", file=sys.stderr)
            ok = False

        dead_subb = {"SUBA": b21_nodes["SUBA"], "SUBB": [{**n, "_dead_tcp": True} if "Whitelist2" in str(n.get("name") or "") else n for n in b21_nodes["SUBB"]]}
        mh_ios2 = mod.build_mihomo_config(b21_state, dead_subb, mobile=True, ios=True)
        px_sec2 = mh_ios2.split("proxies:\n", 1)[-1].split("\nproxy-groups:", 1)[0]
        comm_cnt2 = sum(1 for _ln in px_sec2.splitlines() if _ln.startswith("  - name: ") and not _ln.startswith('  - name: "VPS') and "→ VPS" not in _ln)
        bs_blk2 = mh_ios2.split('  - name: "VPN (БС) Авто"\n', 1)[1].split("  - name: ", 1)[0]
        bs_items2 = [_ln.strip()[2:].strip().strip('"') for _ln in bs_blk2.split("    proxies:\n", 1)[1].split("    url:", 1)[0].splitlines() if _ln.strip().startswith("- ") and _ln.strip() != "- REJECT"]
        if comm_cnt2 > 14 or len(bs_items2) != 5 or any("Whitelist2" in x for x in bs_items2[:4]) or not all(any(tag in x for x in bs_items2[:4]) for tag in ("БС-3", "БС-4", "БС-1", "БС-2")) or "Whitelist2" not in bs_items2[4]:
            print("[FAIL] Regression gate B21 mihomo-ios alive-before-dead БС check failed", file=sys.stderr)
            ok = False

        sb_ios = mod.build_singbox_config(b21_state, b21_nodes["SUBA"] + b21_nodes["SUBB"], mobile=True, ios=True)
        dns_srvs = {s.get("tag"): s for s in ((sb_ios.get("dns") or {}).get("servers") or []) if isinstance(s, dict)}
        dns_rules = (sb_ios.get("dns") or {}).get("rules") or []
        idx_dc = next((i for i, r in enumerate(dns_rules) if isinstance(r, dict) and r.get("server") == "dns-controld"), -1)
        idx_dr = next((i for i, r in enumerate(dns_rules) if isinstance(r, dict) and r.get("server") == "dns-rethink"), -1)
        idx_db = next((i for i, r in enumerate(dns_rules) if isinstance(r, dict) and r.get("server") == "dns-bs"), -1)
        if (dns_srvs.get("dns-bs") or {}).get("detour") != "VPN (БС) Авто" or not (0 <= idx_dc < idx_dr < idx_db):
            print("[FAIL] Regression gate B21 sing-box 3-tier dns-bs failed", file=sys.stderr)
            ok = False
        if mod.probe_wl_ws_liveness(b21_nodes["SUBB"]) != set():
            print("[FAIL] Regression gate B21: probe_wl_ws_liveness must skip RFC 5737 targets", file=sys.stderr)
            ok = False
        rc_s, err_s = run_singbox_check(sb_ios, sb_bin)
        if rc_s != 0:
            print(f"[FAIL] Regression gate B21 sing-box check failed:\n{err_s}", file=sys.stderr)
            ok = False
        rc_m, err_m = run_mihomo_check(mh_ios, mh_bin, prefix="shytokryto_b21_")
        if rc_m != 0:
            print(f"[FAIL] Regression gate B21 mihomo -t failed:\n{err_m}", file=sys.stderr)
            ok = False
    except Exception as b21_exc:
        print(f"[FAIL] Regression gate B21 exception: {b21_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b22_wave_invariants(mod) -> bool:
    """B22: Wave 1-3 Invariants (3-tier DoH, lanBypass=False, VoIP/collab/49152:65535, EU vs near-reserve, SSH :22)."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    subgen_txt = SUBGEN_SRC.read_text(encoding="utf-8")
    try:
        b21_state, b21_nodes = _make_b21_nodes()
        sb_desk = mod.build_singbox_config(b21_state, b21_nodes["SUBA"] + b21_nodes["SUBB"], mobile=False, ios=False)
        sb_ios = mod.build_singbox_config(b21_state, b21_nodes["SUBA"] + b21_nodes["SUBB"], mobile=True, ios=True)
        for _lbl, _sobj in (("desktop", sb_desk), ("ios", sb_ios)):
            _cid = ((_sobj.get("experimental") or {}).get("cache_file") or {}).get("cache_id")
            _dr = (_sobj.get("dns") or {}).get("rules") or []
            if not _cid or not any(isinstance(r, dict) and r.get("response_rcode") == "SERVFAIL" and r.get("server") == "dns-bs" for r in _dr) or not any(isinstance(r, dict) and r.get("response_rcode") == "REFUSED" and r.get("server") == "dns-bs" for r in _dr):
                print(f"[FAIL] Regression gate B22 sing-box ({_lbl}) 3-tier dns-bs or cache_id invalid", file=sys.stderr)
                ok = False

        nolan_st = {**b21_state, "lanBypass": False}
        sb_nolan = mod.build_singbox_config(nolan_st, b21_nodes["SUBA"], mobile=False)
        mh_nolan = mod.build_mihomo_config(nolan_st, {"SUBA": b21_nodes["SUBA"]}, mobile=False)
        if any(isinstance(r, dict) and r.get("ip_is_private") is True for r in ((sb_nolan.get("route") or {}).get("rules") or [])) or any("IP-CIDR,192.168.0.0/16,DIRECT" in _ln for _ln in mh_nolan.splitlines()):
            print("[FAIL] Regression gate B22: lanBypass=False leaked ip_is_private or LAN_DIRECT_CIDRS", file=sys.stderr)
            ok = False

        mh_ios = mod.build_mihomo_config(b21_state, b21_nodes, mobile=True, ios=True)
        b22_pol, _ = parse_mh_nameserver_policy(mh_ios)
        if (
            "  direct-nameserver-follow-policy: true" not in mh_ios
            or b22_pol.get("+.local") != "system" or b22_pol.get("+.in-addr.arpa") != "system" or b22_pol.get("localhost") != "system"
            or "system" not in b22_pol.get("+.captive.apple.com", "") or "freedns.controld.com/p0" not in b22_pol.get("+.captive.apple.com", "")
            or "system" not in b22_pol.get("+.time.apple.com", "") or "freedns.controld.com/p0" not in b22_pol.get("+.time.apple.com", "")
        ):
            print("[FAIL] Regression gate B22: direct-nameserver-follow-policy or LAN/Captive policy failed", file=sys.stderr)
            ok = False

        dead_ipv4_subs = {"SUBA": [{"name": "🇩🇪 DeadIPv4 Fast", "type": "vless", "server": "198.51.100.5", "port": 443, "uuid": DUMMY_UUID, "_dead_tcp": True}] + b21_nodes["SUBA"], "SUBB": b21_nodes["SUBB"]}
        mh_dead4 = mod.build_mihomo_config(b21_state, dead_ipv4_subs, mobile=True, ios=True)
        fast0 = [_ln.strip()[2:].strip().strip('"') for _ln in mh_dead4.split('  - name: "VPN Быстрый Авто"\n', 1)[1].split("  - name: ", 1)[0].split("    proxies:\n", 1)[1].split("    url:", 1)[0].splitlines() if _ln.strip().startswith("- ")]
        mh_prov = mod.build_mihomo_config(b21_state, {}, mobile=False)
        prov_blk = mh_prov.split("proxy-providers:\n", 1)[1].split("\nproxies:", 1)[0] if "proxy-providers:\n" in mh_prov else ""
        if not fast0 or "DeadIPv4" in fast0[0] or 'proxy: "VPS · Основной"' not in prov_blk or '"VPN Авто"' in prov_blk or "→" in prov_blk:
            print("[FAIL] Regression gate B22: dead IPv4 skipped or proxy-providers direct VPS proxy failed", file=sys.stderr)
            ok = False

        deg_vo_st = {**b21_state, "routingMode": "vpn_only"}
        sb_deg = mod.build_singbox_config(deg_vo_st, [], mobile=False)
        mh_deg = mod.build_mihomo_config(deg_vo_st, [], mobile=False, degraded_no_nodes=True)
        mh_deg_dual = mod.build_mihomo_config(b21_state, {}, mobile=False)
        deg_tor = next((o for o in (sb_deg.get("outbounds") or []) if isinstance(o, dict) and o.get("tag") == "🧲 Торренты"), {})
        if not any(isinstance(r, dict) and r.get("action") == "predefined" and r.get("rcode") == "REFUSED" for r in ((sb_deg.get("dns") or {}).get("rules") or [])) or deg_tor.get("default") != "REJECT" or '  - name: "🧲 Торренты"\n    type: select\n    proxies:\n      - "REJECT"' not in mh_deg:
            print("[FAIL] Regression gate B22: degraded_no_nodes fail-closed DNS/Torrents check failed", file=sys.stderr)
            ok = False
        for _sb_lbl, _sb_cfg in (("desktop", sb_desk), ("degraded_vo", sb_deg)):
            rc, err = run_singbox_check(_sb_cfg, sb_bin)
            if rc != 0:
                print(f"[FAIL] Regression gate B22 sing-box check ({_sb_lbl}):\n{err}", file=sys.stderr)
                ok = False
        for _mh_lbl, _mh_txt in (("degraded_dual", mh_deg_dual), ("degraded_vo", mh_deg)):
            rc, err = run_mihomo_check(_mh_txt, mh_bin, prefix=f"shytokryto_b22_{_mh_lbl}_")
            if rc != 0:
                print(f"[FAIL] Regression gate B22 mihomo -t ({_mh_lbl}):\n{err}", file=sys.stderr)
                ok = False

        for _pt_rng_list in (mod.GAME_UDP_PORT_RANGES_SB, mod.GAME_TCP_PORT_RANGES_SB, mod.GAME_UDP_PORT_RANGES_MH, mod.GAME_TCP_PORT_RANGES_MH):
            for _pt_r in _pt_rng_list:
                _pa, _pb = (int(_x) for _x in _pt_r.split(":" if ":" in _pt_r else "-"))
                if _pa <= 5349 <= _pb or (_pt_rng_list in (mod.GAME_UDP_PORT_RANGES_SB, mod.GAME_UDP_PORT_RANGES_MH) and _pa <= 7882 <= _pb):
                    print(f"[FAIL] Regression gate B22: port 5349/7882 overlapped in {_pt_r}", file=sys.stderr)
                    ok = False

        sb_and = mod.build_singbox_config(b21_state, b21_nodes["SUBA"] + b21_nodes["SUBB"], mobile=True, ios=False)
        for _vlbl, _vobj, _gm_tag in (("desktop", sb_desk, "🎮 Игры"), ("android", sb_and, "Игры"), ("ios", sb_ios, "Игры")):
            _vo = {o.get("tag"): o for o in (_vobj.get("outbounds") or []) if isinstance(o, dict)}
            _zc_bs = _vo.get("Звонки (БС)") or {}
            _zc_auto = _vo.get("Звонки Авто") or {}
            if (
                _zc_bs.get("type") != "selector"
                or _zc_bs.get("default") != "Звонки Авто"
                or _zc_bs.get("outbounds") != ["Звонки Авто", "VPN (БС) Авто"]
                or _zc_bs.get("interrupt_exist_connections") is not True
                or _zc_auto.get("type") != "urltest"
                or "VPN (БС) Авто" in (_zc_auto.get("outbounds") or [])
            ):
                print(f"[FAIL] Regression gate B22 ({_vlbl}): sing-box Звонки (БС) selector invalid: {_zc_bs}", file=sys.stderr)
                ok = False
            _vr = (_vobj.get("route") or {}).get("rules") or []
            _iv_gm = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == _gm_tag and "5000:5059" in (r.get("port_range") or [])), -1)
            _iv_udp = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and r.get("network") == ["udp"] and {596, 1400, 5349, 7882, 22466}.issubset(set(r.get("port") or []))), -1)
            _iv_tcp = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and r.get("network") == ["tcp"] and {5222, 5349, 7881, 8801, 8802}.issubset(set(r.get("port") or []))), -1)
            _iv_rng = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and r.get("network") == ["udp"] and "32000:32500" in (r.get("port_range") or [])), -1)
            _iv_chime = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and "99.77.128.0/18" in (r.get("ip_cidr") or [])), -1)
            _iv_ft = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and "17.0.0.0/8" in (r.get("ip_cidr") or []) and 16393 in (r.get("port") or [])), -1)
            _iv_cmh = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and not r.get("network") and "CallsMediaHelper" in (r.get("process_name") or [])), -1)
            _iv_qrej = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
            _ru_tcp = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and "geoip-ru" in (r.get("rule_set") or []) and not r.get("port")), -1)
            _iv_ephem = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("network") == ["udp"] and r.get("port_range") == ["49152:65535"] and r.get("outbound") == "Звонки (БС)"), -1)
            _unscoped_geo = any(isinstance(r, dict) and any(t in (r.get("rule_set") or []) for t in ("geoip-ru", "geoip-by", "geoip-az")) and not r.get("port") and r.get("network") != ["tcp"] for r in _vr)
            _udp_fb = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("network") == ["udp"] and set(r.keys()) == {"network", "outbound"} and r.get("outbound") == _gm_tag), -1)
            _iv_proc = next((i for i, r in enumerate(_vr) if isinstance(r, dict) and r.get("outbound") == "Звонки (БС)" and r.get("network") == ["udp"] and ({"Telegram", "Slack", "Figma", "Miro", "MSTeams"}.issubset(set(r.get("process_name") or [])) or {"org.telegram.messenger", "com.Slack", "com.microsoft.teams"}.issubset(set(r.get("package_name") or [])))), -1)
            if (
                not (0 <= _iv_udp < _iv_gm and 0 <= _iv_tcp < _iv_gm and 0 <= _iv_rng < _iv_gm and 0 <= _iv_ft < _iv_gm and 0 <= _iv_chime < _iv_gm)
                or (_vlbl == "desktop" and not (0 <= _iv_cmh < _iv_gm)) or (_vlbl != "desktop" and _iv_cmh >= 0)
                or _unscoped_geo or _ru_tcp < 0 or _iv_qrej < 0 or not (_iv_qrej < _ru_tcp < _iv_ephem < _udp_fb)
                or (_vlbl != "ios" and not (0 <= _iv_proc < _iv_gm)) or (_vlbl == "ios" and any(isinstance(r, dict) and ("process_name" in r or "package_name" in r) for r in _vr))
            ):
                print(f"[FAIL] Regression gate B22 ({_vlbl}): sing-box VoIP / TCP geoip-ru / ephemeral UDP invariants failed", file=sys.stderr)
                ok = False

        mh_desk = mod.build_mihomo_config(b21_state, b21_nodes, mobile=False)
        mh_and = mod.build_mihomo_config(b21_state, b21_nodes, mobile=True, ios=False)
        for _mc_lbl, _mc_txt, _mc_hdr, _mc_exp in (
            ("desktop", mh_desk, '  - name: "VPN Авто → VPS"\n', '- "VPN → VPS (Основной)"'),
            ("android", mh_and, '  - name: "VPN Авто → VPS DE · Vision"\n', '- "VPN → VPS #1"'),
            ("ios", mh_ios, '  - name: "VPN Авто → VPS DE · Vision"\n', '- "VPN → VPS #1"'),
        ):
            _mc_blk = _mc_txt.split(_mc_hdr, 1)[1].split("\n  - name: ", 1)[0] if _mc_hdr in _mc_txt else ""
            _mc_fast = _mc_txt.split('  - name: "VPN Быстрый Авто"\n', 1)[1].split("\n  - name: ", 1)[0] if '  - name: "VPN Быстрый Авто"\n' in _mc_txt else ""
            _mc_calls = _mc_txt.split('  - name: "Звонки Авто"\n', 1)[1].split("\n  - name: ", 1)[0] if '  - name: "Звонки Авто"\n' in _mc_txt else ""
            _mc_px = _mc_txt.split("\nproxies:\n", 1)[1].split("\nproxy-groups:\n", 1)[0] if "\nproxies:\n" in _mc_txt else ""
            _mc_vps_m = '- "VPS · Основной"' if _mc_lbl == "desktop" else '- "VPS DE · Основной"'
            _idx_cf = _mc_calls.find('- "VPN Быстрый Авто"')
            _idx_cv = _mc_calls.find(_mc_vps_m)
            _idx_ca = _mc_calls.find('- "VPN Авто"')
            _idx_gm_blk = _mc_txt.find("# === BLOCK 2C2: GAMES")
            _idx_voip_u = _mc_txt.find("DST-PORT,596-599/1400/3478-3481/5349/7882/8801-8810/19302-19309/5242-5243/22466/32000-32500")
            _idx_voip_t = _mc_txt.find("DST-PORT,5222/5349/7881/8801-8802")
            _idx_chime = _mc_txt.find("  - IP-CIDR,99.77.128.0/18,Звонки Авто,no-resolve\n")
            _idx_ft_16k = _mc_txt.find("16384-16387/16393-16402/3478-3497")
            _idx_qrej = _mc_txt.find("  - AND,((NETWORK,udp),(DST-PORT,443)),REJECT\n")
            _idx_tcp_geo = _mc_txt.find("AND,((NETWORK,tcp),(RULE-SET,geoip-ru,no-resolve))")
            _idx_ephem = _mc_txt.find("  - AND,((NETWORK,udp),(DST-PORT,49152-65535)),Звонки Авто\n")
            _mc_gm_tag = "🎮 Игры" if _mc_lbl == "desktop" else "Игры"
            _idx_udp_fb = _mc_txt.find(f"  - NETWORK,udp,{_mc_gm_tag}\n")
            _idx_match = _mc_txt.find("  - MATCH,")
            _proc_tok = "AND,((PROCESS-NAME,Slack),(NETWORK,udp)),Звонки Авто" if _mc_lbl == "desktop" else ("AND,((PROCESS-NAME,com.Slack),(NETWORK,udp)),Звонки Авто" if _mc_lbl == "android" else "")
            _idx_proc = _mc_txt.find(_proc_tok) if _proc_tok else -1
            _idx_cmh = _mc_txt.find("  - PROCESS-NAME,CallsMediaHelper,Звонки Авто\n")
            if (
                "type: url-test" not in _mc_blk or "interval: 30" not in _mc_blk or "timeout: 3000" not in _mc_blk
                or "max-failed-times: 1" not in _mc_blk or "tolerance: 100" not in _mc_blk or _mc_exp not in _mc_blk or '- "VPN → VPS #1"' not in _mc_blk
                or (_mc_lbl == "desktop" and "  mtu: 1500\n" not in _mc_txt)
                or (_mc_lbl == "desktop" and "interval: 30" not in _mc_fast) or (_mc_lbl != "desktop" and "interval: 60" not in _mc_fast)
                or "tolerance: 100" not in _mc_fast or "packet-encoding: xudp" not in _mc_px
                or "lazy: false" not in _mc_calls or "timeout: 4000" not in _mc_calls or "max-failed-times: 2" not in _mc_calls
                or not (0 <= _idx_cf < _idx_cv < _idx_ca)
                or min(_idx_voip_u, _idx_voip_t, _idx_chime, _idx_ft_16k) < 0 or _idx_gm_blk < 0
                or max(_idx_voip_u, _idx_voip_t, _idx_chime, _idx_ft_16k) >= _idx_gm_blk
                or bool(re.search(r"(?m)^\s*-\s*RULE-SET,geoip-(?:ru|by|az),", _mc_txt))
                or _idx_tcp_geo < 0 or _idx_qrej < 0 or _idx_ephem < 0 or not (_idx_qrej < _idx_tcp_geo < _idx_ephem < _idx_udp_fb < _idx_match)
                or (_mc_lbl == "desktop" and not (0 <= _idx_cmh < _idx_gm_blk)) or (_mc_lbl != "desktop" and "CallsMediaHelper" in _mc_txt)
                or (_mc_lbl != "ios" and not (0 <= _idx_proc < _idx_gm_blk)) or (_mc_lbl == "ios" and "PROCESS-NAME" in _mc_txt)
            ):
                print(f"[FAIL] Regression gate B22 ({_mc_lbl}): Mihomo multi-chain/VoIP/TCP-geoip/ephemeral check failed", file=sys.stderr)
                ok = False

        eu_only_nodes = [
            {"name": "🇩🇪 Германия", "type": "vless", "server": "198.51.100.11", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇰🇿 Алматы", "type": "vless", "server": "198.51.100.12", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇹🇷 Стамбул", "type": "vless", "server": "198.51.100.13", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇦🇪 Дубай", "type": "vless", "server": "198.51.100.14", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇧🇷 Бразилия", "type": "vless", "server": "198.51.100.15", "port": 443, "uuid": DUMMY_UUID},
        ]
        eu_sb = mod.build_singbox_config(b21_state, eu_only_nodes, mobile=False)
        eu_outs = {o.get("tag"): o for o in (eu_sb.get("outbounds") or []) if isinstance(o, dict)}
        eu_fast = (eu_outs.get("VPN Быстрый Авто") or {}).get("outbounds") or []
        eu_res = (eu_outs.get("VPN Резерв Авто") or {}).get("outbounds") or []
        eu_mh = mod.build_mihomo_config(b21_state, {"SUBA": eu_only_nodes}, mobile=False)
        eu_mh_fast = eu_mh.split('  - name: "VPN Быстрый Авто"\n', 1)[1].split("\n  - name: ", 1)[0]
        eu_mh_res = eu_mh.split('  - name: "VPN Резерв Авто"\n', 1)[1].split("\n  - name: ", 1)[0]
        _b22_ios_xhttp_bs = list(mh_ios.split('  - name: "VPN (БС) Авто"\n', 1)[1].split("  - name: ", 1)[0].split("    proxies:\n", 1)[1].split("    url:", 1)[0].splitlines())
        _b22_ios_bs_clean = [_ln.strip()[2:].strip().strip('"') for _ln in _b22_ios_xhttp_bs if _ln.strip().startswith("- ") and _ln.strip() != "- REJECT"]
        if (
            (eu_outs.get("VPN Быстрый Авто") or {}).get("tolerance") != 100 or (eu_outs.get("VPN Резерв Авто") or {}).get("tolerance") != 60
            or "🇩🇪 Германия" not in eu_fast or any(x in eu_fast for x in ("🇰🇿 Алматы", "🇹🇷 Стамбул", "🇦🇪 Дубай", "🇧🇷 Бразилия"))
            or not {"🇰🇿 Алматы", "🇹🇷 Стамбул", "🇦🇪 Дубай"}.issubset(set(eu_res)) or "🇧🇷 Бразилия" in eu_res
            or "Германия" not in eu_mh_fast or any(x in eu_mh_fast for x in ("Алматы", "Стамбул", "Дубай", "Бразилия"))
            or "tolerance: 60" not in eu_mh_res or not all(x in eu_mh_res for x in ("Алматы", "Стамбул", "Дубай")) or "Бразилия" in eu_mh_res
            or not ("БС-3" in _b22_ios_bs_clean[0] and "БС-4" in _b22_ios_bs_clean[1])
        ):
            print("[FAIL] Regression gate B22: near-reserve / non-EU exclusion / iOS XHTTP БС grouping check failed", file=sys.stderr)
            ok = False

        # Push & Messenger БС hardening assertions (APNs/FCM skip-domain, RU push/MAX Real-IP, sing-box Звонки (БС))
        sb_vo_bs = mod.build_singbox_config({**b21_state, "routingMode": "vpn_only"}, b21_nodes["SUBA"] + b21_nodes["SUBB"], mobile=True, ios=True)
        sb_vo_outs = {o.get("tag"): o for o in (sb_vo_bs.get("outbounds") or []) if isinstance(o, dict)}
        sb_vo_zc = sb_vo_outs.get("Звонки (БС)") or {}
        if sb_vo_zc.get("type") != "selector" or sb_vo_zc.get("default") != "VPN Авто" or sb_vo_zc.get("outbounds") != ["VPN Авто", "VPN (БС) Авто"]:
            print(f"[FAIL] Regression gate B22: vpn_only sing-box Звонки (БС) selector invalid: {sb_vo_zc}", file=sys.stderr)
            ok = False
        if "Звонки (БС)" in eu_outs or not any(isinstance(r, dict) and r.get("outbound") == "Звонки Авто" for r in ((eu_sb.get("route") or {}).get("rules") or [])):
            print("[FAIL] Regression gate B22: no-БС sing-box profile must omit Звонки (БС) and route directly to Звонки Авто", file=sys.stderr)
            ok = False
        for _sb_p_lbl, _sb_p_obj in (("ios_dual", sb_ios), ("android_dual", sb_and), ("ios_vpn_only", sb_vo_bs)):
            _rc_p, _err_p = run_singbox_check(_sb_p_obj, sb_bin)
            if _rc_p != 0:
                print(f"[FAIL] Regression gate B22 sing-box check ({_sb_p_lbl}):\n{_err_p}", file=sys.stderr)
                ok = False
        for _mh_p_lbl, _mh_p_txt in (("desktop", mh_desk), ("android", mh_and), ("ios", mh_ios)):
            _skip_blk_p = _mh_p_txt.split("skip-domain:", 1)[1].split("skip-dst-address:", 1)[0]
            _fk_blk_p = _mh_p_txt.split("fake-ip-filter:", 1)[1].split("default-nameserver:", 1)[0]
            if "ports: [443, 8443, 5223, 2197, 5228-5230]" not in _mh_p_txt:
                print(f"[FAIL] Regression gate B22 ({_mh_p_lbl}): sniffer TLS ports altered", file=sys.stderr)
                ok = False
            for _req_skip in (
                "+.courier-push-apple.com.akadns.net", "+.push-apple.com.akadns.net",
                "mtalk.google.com", "+.mtalk.google.com", "mobile-gtalk.l.google.com",
                "+.mobile-gtalk.l.google.com", "mtalk.l.google.com",
            ):
                if _req_skip not in _skip_blk_p:
                    print(f"[FAIL] Regression gate B22 ({_mh_p_lbl}): skip-domain missing {_req_skip}", file=sys.stderr)
                    ok = False
            for _req_real in ("vkpns.vk.com", "vkpns.vk.ru", "vkpns.rustore.ru", "oneme.ru"):
                if f"+.{_req_real}" not in _fk_blk_p or f"DOMAIN-SUFFIX,{_req_real}," not in _mh_p_txt:
                    print(f"[FAIL] Regression gate B22 ({_mh_p_lbl}): missing Real-IP or rule for {_req_real}", file=sys.stderr)
                    ok = False
            if "IP-CIDR,17.242.216.0/21,Push,no-resolve" not in _mh_p_txt and "IP-CIDR,17.242.216.0/21,🔔 Push,no-resolve" not in _mh_p_txt:
                print(f"[FAIL] Regression gate B22 ({_mh_p_lbl}): missing EU APNs IP-CIDR 17.242.216.0/21", file=sys.stderr)
                ok = False
        _sb_dns_txt = json.dumps((sb_ios.get("dns") or {}).get("rules") or [], ensure_ascii=False)
        _sb_rt_txt = json.dumps((sb_ios.get("route") or {}).get("rules") or [], ensure_ascii=False)
        for _req_sb_real in ("vkpns.vk.com", "vkpns.vk.ru", "vkpns.rustore.ru", "oneme.ru"):
            if _req_sb_real not in _sb_dns_txt or _req_sb_real not in _sb_rt_txt:
                print(f"[FAIL] Regression gate B22 (sb_ios): missing Real-IP/route for {_req_sb_real}", file=sys.stderr)
                ok = False
        if "17.242.216.0/21" not in _sb_rt_txt:
            print("[FAIL] Regression gate B22 (sb_ios): missing EU APNs CIDR 17.242.216.0/21", file=sys.stderr)
            ok = False
        if len(mh_ios.encode("utf-8")) > 70 * 1024:
            print(f"[FAIL] Regression gate B22: mihomo-ios.yaml exceeded 70 KB ({len(mh_ios.encode('utf-8'))} B)", file=sys.stderr)
            ok = False
        rc_c, err_c = run_mihomo_check(mh_desk, mh_bin, prefix="shytokryto_b22_chain_")
        if rc_c != 0:
            print(f"[FAIL] Regression gate B22 mihomo -t (desktop multi-chain):\n{err_c}", file=sys.stderr)
            ok = False

        mh_fast_blk = mh_desk.split('  - name: "VPN Быстрый Авто"\n', 1)[1].split("\n  - name: ", 1)[0] if '  - name: "VPN Быстрый Авто"\n' in mh_desk else ""
        mh_games_auto_blk = mh_desk.split('  - name: "VPN Игры Авто"\n', 1)[1].split("\n  - name: ", 1)[0] if '  - name: "VPN Игры Авто"\n' in mh_desk else ""
        if (
            "5244-5348" not in mh_desk or "5350-5700" not in mh_desk
            or "5231-5348" not in mh_desk or "5350-5431" not in mh_desk or "5433-5700" not in mh_desk
            or "7000-7881" not in mh_desk or "7883-8010" not in mh_desk or "30000-31000" not in mh_desk or "4001-4009" not in mh_desk
            or "ports: [80, 8080, 8880]" not in mh_ios
            or "5244-5700" in subgen_txt or "5231-5700" in subgen_txt or "5244-5600" in subgen_txt or "5231-5600" in subgen_txt
            or "ad.mail.ru" in subgen_txt or "alt-ad.mail.ru" in subgen_txt
            or "DOMAIN-SUFFIX,vk-apps.com" not in mh_desk or "DOMAIN-SUFFIX,my.com" not in mh_desk
            or "tolerance: 100" not in mh_fast_blk or "Алматы" in mod.FAST_EU_PATTERN or "Бельг" not in mod.FAST_EU_PATTERN or "Стамбул" in mod.FAST_EU_PATTERN
            or "type: url-test" not in mh_games_auto_blk or "Алматы" in mh_games_auto_blk
            or "timeout: 4000\n    max-failed-times: 2" not in mh_desk
            or "99.77.128.0/18" not in mod.NON_META_VOIP_CIDRS or not {"livekit.io", "agora.io"}.issubset(set(mod.WORLD_VOIP_DOMAINS))
            or not all(x in subgen_txt for x in ('"Telegram"', '"Slack"', '"Figma"', '"Miro"', '"MSTeams"', '"com.Slack"', '"com.microsoft.teams"'))
            or not {"taxsee.com", "taxsee.pro", "wheely.com", "taxovichkoff.com"}.issubset(set(mod.RU_DOMAINS))
            or not all(f"  - DOMAIN-SUFFIX,{d},🇷🇺 РФ" in mh_desk for d in ("taxsee.com", "taxsee.pro", "wheely.com", "taxovichkoff.com"))
            or "16393-16402" not in mh_desk or '"CallsMediaHelper"' not in subgen_txt
            or "mtu: 1500" not in mh_desk or "mtu: 1400" not in mh_and or "mtu: 1280" not in mh_ios
            or "DST-PORT,49152-65535" not in mh_desk or "  - NETWORK,udp,🎮 Игры" not in mh_desk
        ):
            print("[FAIL] Regression gate B22: subgen VoIP/collab/taxi/carved-ports parity failed", file=sys.stderr)
            ok = False

        # Desktop SSH :22 DIRECT must precede hairpin-free VPS Доступ Авто
        sb_drules = (sb_desk.get("route") or {}).get("rules") or []
        sb_douts = {o.get("tag"): o for o in (sb_desk.get("outbounds") or []) if isinstance(o, dict)}
        sb_vps_acc = sb_douts.get("VPS Доступ Авто") or {}
        mh_vps_acc = mh_desk.split('  - name: "VPS Доступ Авто"\n', 1)[1].split("\n  - name: ", 1)[0] if '  - name: "VPS Доступ Авто"\n' in mh_desk else ""
        idx_sb_ssh_ip = next((i for i, r in enumerate(sb_drules) if isinstance(r, dict) and r.get("port") == [22] and r.get("ip_cidr") == ["203.0.113.10/32"] and r.get("outbound") == "DIRECT"), -1)
        idx_sb_ssh_dom = next((i for i, r in enumerate(sb_drules) if isinstance(r, dict) and r.get("port") == [22] and r.get("domain") == ["edge.example.com"] and r.get("outbound") == "DIRECT"), -1)
        idx_sb_vps_h = next((i for i, r in enumerate(sb_drules) if isinstance(r, dict) and r.get("domain") == ["edge.example.com"] and r.get("outbound") == "VPS Доступ Авто" and "port" not in r), -1)
        idx_mh_ssh_ip = mh_desk.find("AND,((IP-CIDR,203.0.113.10/32,no-resolve),(DST-PORT,22)),DIRECT")
        idx_mh_ssh_dom = mh_desk.find("AND,((DOMAIN,edge.example.com),(DST-PORT,22)),DIRECT")
        idx_mh_vps_h = mh_desk.find("DOMAIN,edge.example.com,VPS Доступ Авто")
        if (
            not (0 <= idx_sb_ssh_ip < idx_sb_vps_h and 0 <= idx_sb_ssh_dom < idx_sb_vps_h)
            or not (0 <= idx_mh_ssh_ip < idx_mh_vps_h and 0 <= idx_mh_ssh_dom < idx_mh_vps_h)
            or sb_vps_acc.get("url") != "https://edge.example.com/" or "VPS" in (sb_vps_acc.get("outbounds") or [])
            or "https://edge.example.com/" not in mh_vps_acc or '      - "VPS"' in mh_vps_acc
        ):
            print("[FAIL] Regression gate B22: desktop SSH :22 DIRECT must precede hairpin-free VPS Доступ Авто", file=sys.stderr)
            ok = False
    except Exception as b22_exc:
        print(f"[FAIL] Regression gate B22 exception: {b22_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b23_meta_magnit_and_failover(mod) -> bool:
    """B23: Facebook 1-hop static CDN + Meta DNS/QUIC, Magnit Real-IP + exclude_package, anti-flap & 4-tier VPS fallback."""
    ok = True
    subgen_txt = SUBGEN_SRC.read_text(encoding="utf-8")
    try:
        b21_state, b21_nodes = _make_b21_nodes()
        sb_desk = mod.build_singbox_config(b21_state, b21_nodes["SUBA"] + b21_nodes["SUBB"], mobile=False, ios=False)
        mh_desk = mod.build_mihomo_config(b21_state, b21_nodes, mobile=False)
        mh_and = mod.build_mihomo_config(b21_state, b21_nodes, mobile=True, ios=False)
        mh_ios = mod.build_mihomo_config(b21_state, b21_nodes, mobile=True, ios=True)
        dead_subb = {"SUBA": b21_nodes["SUBA"], "SUBB": [{**n, "_dead_tcp": True} if "Whitelist2" in str(n.get("name") or "") else n for n in b21_nodes["SUBB"]]}

        if (
            "static.xx.fbcdn.net" not in mod.STATIC_MEDIA_CDN_DOMAINS
            or "app-site-association.cdn-apple.com" not in mod.STATIC_MEDIA_CDN_DOMAINS
            or not {"facebook.net", "fb.com", "fb.me", "fb.watch", "fb.gg", "instagr.am", "ig.me", "m.me", "meta.com"}.issubset(set(mod.GLOBAL_STREAMING_DOMAINS))
            or not {"facebook.com", "fb.watch", "fb.gg", "instagr.am", "ig.me", "m.me", "meta.com"}.issubset(set(mod.META_CONTROL_QUIC_DOMAINS))
            or not {"magnit.tech", "magnit.com", "magnit.app", "magnit.delivery", "yandexcloud.net", "terratraf.io"}.issubset(set(mod.RU_DOMAINS))
            or not {"magnit.ru", "magnit.tech", "magnit.com", "tander.ru", "mgc-loyalty.ru"}.issubset(set(mod.MAGNIT_REAL_IP_DOMAINS))
            or "ru.tander.magnit" not in mod.MAGNIT_ANDROID_PACKAGES
        ):
            print("[FAIL] Regression gate B23: subgen Facebook/Meta/Apple AASA/Magnit constants missing", file=sys.stderr)
            ok = False

        fb_rule = next((r for r in ((sb_desk.get("route") or {}).get("rules") or []) if isinstance(r, dict) and "static.xx.fbcdn.net" in (r.get("domain_suffix") or [])), {})
        fb_net_rule = next((r for r in ((sb_desk.get("route") or {}).get("rules") or []) if isinstance(r, dict) and "facebook.net" in (r.get("domain_suffix") or [])), {})
        mh_st_fb = mh_desk.find("- DOMAIN-SUFFIX,static.xx.fbcdn.net,VPN Авто")
        mh_aasa = mh_desk.find("- DOMAIN-SUFFIX,app-site-association.cdn-apple.com,VPN Авто")
        mh_glob_fb = mh_desk.find("- DOMAIN-SUFFIX,facebook.com,🌍 Мир")
        if fb_rule.get("outbound") != "VPN Авто" or "app-site-association.cdn-apple.com" not in (fb_rule.get("domain_suffix") or []) or fb_net_rule.get("outbound") != "🌍 Мир" or not (0 <= mh_st_fb < mh_glob_fb) or not (0 <= mh_aasa < mh_glob_fb):
            print("[FAIL] Regression gate B23: static.xx.fbcdn.net & AASA must route 1-hop VPN Авто ahead of 🌍 Мир", file=sys.stderr)
            ok = False

        sb_dr = (sb_desk.get("route") or {}).get("rules") or []
        sb_qrej = next((i for i, r in enumerate(sb_dr) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
        sb_meta_q = next((i for i, r in enumerate(sb_dr) if isinstance(r, dict) and r.get("network") == ["udp"] and r.get("port") == [443] and "fb.watch" in (r.get("domain_suffix") or [])), -1)
        sb_vo = mod.build_singbox_config({**b21_state, "routingMode": "vpn_only", "defaults": {"world": "VPN Авто"}}, b21_nodes["SUBA"][:2], mobile=True)
        sb_vo_meta = any(isinstance(r, dict) and r.get("network") == ["udp"] and r.get("port") == [443] and "fb.watch" in (r.get("domain_suffix") or []) for r in ((sb_vo.get("route") or {}).get("rules") or []))
        mh_qrej = mh_desk.find("  - AND,((NETWORK,udp),(DST-PORT,443)),REJECT")
        mh_meta_q = mh_desk.find("  - AND,((NETWORK,udp),(DST-PORT,443),(OR,((DOMAIN-SUFFIX,facebook.com)")
        mh_cdnig = mh_desk.find("- DOMAIN-SUFFIX,cdninstagram.com,🌍 Мир")
        mh_vo = mod.build_mihomo_config({**b21_state, "routingMode": "vpn_only", "defaults": {"world": "VPN Авто"}}, raw_nodes_by_sub={"sub-a": b21_nodes["SUBA"][:2]}, mobile=True)
        mh_sniffer = mh_ios.split("sniffer:", 1)[1].split("tun:", 1)[0]
        mh_skip = mh_sniffer.split("skip-dst-address:", 1)[1]
        if (
            not (0 <= sb_meta_q < sb_qrej) or sb_vo_meta
            or not (0 <= mh_meta_q < mh_qrej) or not (mh_qrej < mh_cdnig)
            or "(DOMAIN-SUFFIX,fb.watch)" in mh_vo
            or "198.18.0.0/15" in mh_skip or "149.154.160.0/20" not in mh_skip
            or "override-destination: true" not in mh_sniffer or "cloudflare-ech.com" not in mh_sniffer
            or "store-fake-ip: false" not in mh_ios
            or (sb_desk.get("log") or {}).get("level") != "error"
            or ((sb_desk.get("experimental") or {}).get("cache_file") or {}).get("store_fakeip") is not False
            or "log-level: error" not in mh_desk
            or "store-fake-ip: false" not in mh_desk
            or "app-site-association.cdn-apple.com" not in subgen_txt or "META_CONTROL_QUIC_DOMAINS" not in subgen_txt or "cloudflare-ech.com" not in subgen_txt
        ):
            print("[FAIL] Regression gate B23: Meta UDP/443 QUIC exemption or stale Fake-IP sniffer recovery failed", file=sys.stderr)
            ok = False

        dz_nodes = [
            {"name": "🇳🇱 Fast EU", "type": "vless", "server": "198.51.100.41", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇷🇺 Moscow", "type": "vless", "server": "198.51.100.42", "port": 443, "uuid": DUMMY_UUID},
        ]
        for _mode, _forbid, _ru in (("direct", False, "DIRECT"), ("vpn", False, "VPN РФ Авто"), ("forbid_dir", True, "DIRECT")):
            _st = {**b21_state, "forbidDirectByDirection": {"RU": _forbid}, "defaults": {"world": "VPN Авто → VPS", "ru": _ru}}
            _sb_and = mod.build_singbox_config(_st, dz_nodes, mobile=True, ios=False)
            _sb_ios = mod.build_singbox_config(_st, dz_nodes, mobile=True, ios=True)
            _sb_dsk = mod.build_singbox_config(_st, dz_nodes, mobile=False)
            _mh_and = mod.build_mihomo_config(_st, dz_nodes, mobile=True, ios=False)
            _mh_ios = mod.build_mihomo_config(_st, dz_nodes, mobile=True, ios=True)
            _sb_tun = next((ib for ib in (_sb_and.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
            _sb_ios_tun = next((ib for ib in (_sb_ios.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
            _sb_dsk_tun = next((ib for ib in (_sb_dsk.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
            _sb_dns = (_sb_and.get("dns") or {}).get("rules") or []
            _mag_loc = any(isinstance(r, dict) and r.get("server") == "dns-local" and "magnit.tech" in (r.get("domain_suffix") or []) for r in _sb_dns)
            _mag_doh = any(isinstance(r, dict) and r.get("server") == "dns-rethink" and any("magnit.tech" in (sr.get("domain_suffix") or []) for sr in dns_rule_iter_leaf(r)) for r in _sb_dns)
            _fk = _mh_and.split("fake-ip-filter:", 1)[1].split("default-nameserver:", 1)[0]
            _pol, _ = parse_mh_nameserver_policy(_mh_and)
            _want_direct = _mode == "direct"
            _pkgs = _sb_tun.get("exclude_package") or []
            if (
                (_want_direct and ("ru.tander.magnit" not in _pkgs or "exclude-package:\n    - ru.tander.magnit" not in _mh_and or not _mag_loc or "+.magnit.tech" not in _pol))
                or (not _want_direct and ("exclude_package" in _sb_tun or "exclude-package:" in _mh_and or _mag_loc or not _mag_doh or "+.magnit.tech" in _pol))
                or "exclude_package" in _sb_ios_tun or "exclude_package" in _sb_dsk_tun or "exclude-package:" in _mh_ios
                or '"+.magnit.ru"' not in _fk or '"+.magnit.tech"' not in _fk
                or "DOMAIN-SUFFIX,magnit.tech," not in _mh_and or "DOMAIN-SUFFIX,yandexcloud.net," not in _mh_and
            ):
                print(f"[FAIL] Regression gate B23 ({_mode}): Magnit Real-IP or exclude_package check failed", file=sys.stderr)
                ok = False

        mh_auto = mh_desk.split('  - name: "VPN Авто"\n', 1)[1].split("\n  - name: ", 1)[0]
        mh_fast = mh_desk.split('  - name: "VPN Быстрый Авто"\n', 1)[1].split("\n  - name: ", 1)[0]
        eu_nodes_b23 = [
            {"name": "🇩🇪 Германия", "type": "vless", "server": "198.51.100.11", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇰🇿 Алматы", "type": "vless", "server": "198.51.100.12", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇹🇷 Стамбул", "type": "vless", "server": "198.51.100.13", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇦🇪 Дубай", "type": "vless", "server": "198.51.100.14", "port": 443, "uuid": DUMMY_UUID},
            {"name": "🇧🇷 Бразилия", "type": "vless", "server": "198.51.100.15", "port": 443, "uuid": DUMMY_UUID},
        ]
        eu_mh = mod.build_mihomo_config(b21_state, {"SUBA": eu_nodes_b23}, mobile=False)
        mh_res = eu_mh.split('  - name: "VPN Резерв Авто"\n', 1)[1].split("\n  - name: ", 1)[0]
        mh_bs = mh_desk.split('  - name: "VPN (БС) Авто"\n', 1)[1].split("\n  - name: ", 1)[0]
        mh_bs_ch_d = mh_desk.split('  - name: "VPN (БС) Авто → VPS"\n', 1)[1].split("\n  - name: ", 1)[0]
        mh_bs_ch_a = mh_and.split('  - name: "VPN (БС) Авто → VPS DE · Vision"\n', 1)[1].split("\n  - name: ", 1)[0]
        mh_dead_ws = mod.build_mihomo_config(b21_state, dead_subb, mobile=False)
        mh_vps = mh_desk.split('  - name: "VPS"\n', 1)[1].split("\n  - name: ", 1)[0]
        sb_dsk_bs_ch = next((o for o in (sb_desk.get("outbounds") or []) if isinstance(o, dict) and o.get("tag") == "VPN (БС) Авто → VPS"), {})
        if (
            "max-failed-times: 2" not in mh_auto or "interval: 30" not in mh_fast or "max-failed-times: 2" not in mh_fast
            or "interval: 90" not in mh_res or "lazy: false" not in mh_res or "interval: 30" not in mh_bs
            or "type: url-test" not in mh_bs_ch_d or "VPN → VPS (БС) #1" not in mh_bs_ch_d or "VPN → VPS (БС) #2" not in mh_bs_ch_d
            or 'dialer-proxy: "🇹🇷 Турция (БС-3)' not in mh_desk or 'dialer-proxy: "🇸🇪 Швеция Whitelist2' not in mh_desk
            or 'dialer-proxy: "🇨🇭 Швейцария (БС-1)' not in mh_dead_ws
            or "type: url-test" not in mh_bs_ch_a or "VPN → VPS (БС) #1" not in mh_bs_ch_a
            or '  - name: "VPN (БС) Авто → VPS DE · Vision"\n    type: url-test' in mh_ios
            or "VPN Авто → VPS" not in mh_vps or "VPN (БС) Авто → VPS" not in mh_vps
            or sb_dsk_bs_ch.get("type") != "urltest" or "VPN → VPS (БС) #1" not in (sb_dsk_bs_ch.get("outbounds") or [])
        ):
            print("[FAIL] Regression gate B23: anti-flap / multi-candidate БС chain / 4-tier VPS fallback failed", file=sys.stderr)
            ok = False
    except Exception as b23_exc:
        print(f"[FAIL] Regression gate B23 exception: {b23_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b24_rule_toggles(mod) -> bool:
    """B24: Rule/Game ON-OFF enabled flag filtering across desktop/mobile sing-box & Mihomo."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    try:
        b21_state, b21_nodes = _make_b21_nodes()
        b24_state = {
            **b21_state,
            "rules": [
                {"matchType": "DOMAIN-SUFFIX", "value": "enabled-direct.example.com", "target": "DIRECT", "note": "on", "enabled": True},
                {"matchType": "DOMAIN-SUFFIX", "value": "disabled-direct.example.com", "target": "DIRECT", "note": "off", "enabled": False},
                {"matchType": "DOMAIN", "value": "legacy-direct.example.com", "target": "DIRECT", "note": "legacy"},
                {"matchType": "DOMAIN", "value": "disabled-block.example.com", "target": "REJECT", "note": "off", "enabled": False},
            ],
            "games": [
                {"name": "ActiveGame", "domains": ["activegame.example.com"], "enabled": True},
                {"name": "PausedGame", "domains": ["pausedgame.example.com"], "enabled": False},
                {"name": "Steam", "domains": ["steampowered.com", "steamcommunity.com", "steamstatic.com", "steamcontent.com", "steamserver.net", "steamgames.com"], "enabled": False},
            ],
        }
        b24_sb_dsk = mod.build_singbox_config(b24_state, b21_nodes, mobile=False)
        b24_sb_mob = mod.build_singbox_config(b24_state, b21_nodes, mobile=True, ios=False)
        b24_mh_dsk = mod.build_mihomo_config(b24_state, b21_nodes, mobile=False)
        b24_mh_ios = mod.build_mihomo_config(b24_state, b21_nodes, mobile=True, ios=True)
        sb_txt = json.dumps(b24_sb_dsk, ensure_ascii=False) + "\n" + json.dumps(b24_sb_mob, ensure_ascii=False)
        mh_txt = b24_mh_dsk + "\n" + b24_mh_ios
        for must_on in ("enabled-direct.example.com", "legacy-direct.example.com", "activegame.example.com"):
            if must_on not in sb_txt or must_on not in mh_txt:
                print(f"[FAIL] Regression gate B24: enabled/legacy entry missing ({must_on})", file=sys.stderr)
                ok = False
        for must_off in ("disabled-direct.example.com", "disabled-block.example.com", "pausedgame.example.com", "steampowered.com"):
            if must_off in sb_txt or must_off in mh_txt:
                print(f"[FAIL] Regression gate B24: disabled entry leaked ({must_off})", file=sys.stderr)
                ok = False
        rc_s, err_s = run_singbox_check(b24_sb_dsk, sb_bin)
        if rc_s != 0:
            print(f"[FAIL] Regression gate B24 sing-box check failed:\n{err_s}", file=sys.stderr)
            ok = False
        rc_m, err_m = run_mihomo_check(b24_mh_dsk, mh_bin, prefix="shytokryto_b24_")
        if rc_m != 0:
            print(f"[FAIL] Regression gate B24 mihomo -t failed:\n{err_m}", file=sys.stderr)
            ok = False
    except Exception as b24_exc:
        print(f"[FAIL] Regression gate B24 exception: {b24_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b25_stage1_failclosed_liveness_and_vps(mod) -> bool:
    """B25: Zero-node fail-closed sing-box/mihomo DNS, keyed liveness cache, game_tgt DIRECT, url-test fallback, and vps_ops invariants."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    try:
        # 1. sing-box zero-node with Forbid DIRECT + custom rule targeting RU
        zero_state = {
            "schemaVersion": 2,
            "routingMode": "vps_only",
            "enabledDirections": ["RU", "BY", "AZ"],
            "forbidDirectByDirection": {"RU": True, "BY": True, "AZ": True},
            "defaults": {"world": "VPS", "ru": "DIRECT", "by": "DIRECT", "az": "DIRECT"},
            "rules": [{"matchType": "DOMAIN-SUFFIX", "value": "custom-ru.example.com", "target": "🇷🇺 РФ", "enabled": True}],
        }
        sb_zero = mod.build_singbox_config(zero_state, [], mobile=False)
        out_by_tag = {o.get("tag"): o for o in (sb_zero.get("outbounds") or []) if isinstance(o, dict)}
        for dtag in ("🇷🇺 РФ", "🇧🇾 РБ", "🇦🇿 АЗ", "🌍 Мир"):
            ob = out_by_tag.get(dtag) or {}
            if "DIRECT" in (ob.get("outbounds") or []) or ob.get("default") == "DIRECT" or "REJECT" not in (ob.get("outbounds") or []):
                print(f"[FAIL] Gate B25: sing-box zero-node {dtag} leaked DIRECT instead of REJECT: {ob}", file=sys.stderr)
                ok = False
        # Zero-node non-DIRECT categories must also fail closed when defaults.world == "DIRECT"
        zero_direct_world = {
            "schemaVersion": 2,
            "routingMode": "vpn_only",
            "enabledDirections": [],
            "subscriptions": [{"id": "SUBZ", "name": "SubZ", "url": "https://sub.example.com/feed", "enabled": True}],
            "defaults": {"world": "DIRECT", "games": "VPN Игры Авто", "push": "VPN Авто", "exceptions": "VPN Авто"},
        }
        sb_zdw = mod.build_singbox_config(zero_direct_world, [], mobile=False)
        sb_zdw_outs = {o.get("tag"): o for o in (sb_zdw.get("outbounds") or []) if isinstance(o, dict)}
        if sb_zdw_outs.get("🔔 Push", {}).get("default") != "REJECT" or sb_zdw_outs.get("⭐ Исключения", {}).get("default") != "REJECT":
            print(f"[FAIL] Gate B25: sing-box zero-node Push/Exceptions must fail closed when world=DIRECT: {sb_zdw_outs}", file=sys.stderr)
            ok = False
        mh_zdw = mod.build_mihomo_config(zero_direct_world, [], mobile=False)
        if '  - name: "🔔 Push"\n    type: select\n    proxies:\n      - "REJECT"' not in mh_zdw or '  - name: "⭐ Исключения"\n    type: select\n    proxies:\n      - "REJECT"' not in mh_zdw:
            print("[FAIL] Gate B25: mihomo zero-node Push/Exceptions must fail closed when world=DIRECT", file=sys.stderr)
            ok = False
        # Verify mihomo zero_state with subscription allows sub_hosts DNS recovery while failing closed elsewhere
        zero_sub_state = {
            **zero_state,
            "subscriptions": [{"id": "SUBZ", "name": "SubZ", "url": "https://sub.example.com/feed", "enabled": True}],
        }
        mh_zero_sub = mod.build_mihomo_config(zero_sub_state, [], mobile=False)
        if "sub.example.com" not in mh_zero_sub or '"rcode://refused"' not in mh_zero_sub:
            print("[FAIL] Gate B25: mihomo zero-node subscription recovery DNS policy failed", file=sys.stderr)
            ok = False
        custom_ru_rule = next(
            (r for r in (sb_zero.get("route") or {}).get("rules", []) if isinstance(r, dict) and "custom-ru.example.com" in (r.get("domain_suffix") or [])),
            None,
        )
        if not custom_ru_rule or custom_ru_rule.get("action") != "reject":
            print(f"[FAIL] Gate B25: zero-node custom rule targeting 🇷🇺 РФ must reject: {custom_ru_rule}", file=sys.stderr)
            ok = False
        sb_final = (sb_zero.get("route") or {}).get("final")
        world_ob = out_by_tag.get("🌍 Мир") or {}
        if sb_final not in ("REJECT", "🌍 Мир") or (sb_final == "🌍 Мир" and world_ob.get("outbounds") != ["REJECT"]):
            print(f"[FAIL] Gate B25: sing-box zero-node route.final must resolve to REJECT, got final={sb_final}, world={world_ob}", file=sys.stderr)
            ok = False
        rc_s, err_s = run_singbox_check(sb_zero, sb_bin)
        if rc_s != 0:
            print(f"[FAIL] Gate B25: sing-box zero-node schema failed:\n{err_s}", file=sys.stderr)
            ok = False

        # 2. Mihomo zero-node fail-closed DNS uses rcode://refused (never #DIRECT or ISP DoH)
        mh_zero = mod.build_mihomo_config(zero_state, [], mobile=False)
        if '"rcode://refused"' not in mh_zero or "#DIRECT" in mh_zero:
            print("[FAIL] Gate B25: mihomo zero-node fail-closed DNS leaked #DIRECT or missed rcode://refused", file=sys.stderr)
            ok = False
        def_ns_blk = mh_zero.split("default-nameserver:\n", 1)[1].split("  direct-nameserver-follow-policy:", 1)[0]
        if "76.76." in def_ns_blk or "system" not in def_ns_blk:
            print(f"[FAIL] Gate B25: mihomo degraded default-nameserver unexpected:\n{def_ns_blk}", file=sys.stderr)
            ok = False
        rc_m, err_m = run_mihomo_check(mh_zero, mh_bin, prefix="shytokryto_b25_z_")
        if rc_m != 0:
            print(f"[FAIL] Gate B25: mihomo zero-node syntax check failed:\n{err_m}", file=sys.stderr)
            ok = False

        # 3. Mihomo game_tgt respects world==DIRECT & games==DIRECT
        direct_games_state = {
            "schemaVersion": 2,
            "routingMode": "vps_only",
            "enabledDirections": [],
            "defaults": {"world": "DIRECT", "games": "DIRECT"},
        }
        mh_dg = mod.build_mihomo_config(direct_games_state, [], mobile=False)
        if "NETWORK,udp,🎮 Игры" not in mh_dg or "NETWORK,udp,REJECT" in mh_dg:
            print("[FAIL] Gate B25: mihomo game_tgt must stay 🎮 Игры when world=DIRECT and games=DIRECT", file=sys.stderr)
            ok = False
        rc_dg, err_dg = run_mihomo_check(mh_dg, mh_bin, prefix="shytokryto_b25_dg_")
        if rc_dg != 0:
            print(f"[FAIL] Gate B25: mihomo direct-games check failed:\n{err_dg}", file=sys.stderr)
            ok = False

        # 4. Mihomo proxy-providers url-test fallback proxies: REJECT even with forbid_d=False
        prov_state = {
            "schemaVersion": 2,
            "routingMode": "vpn_only",
            "enabledDirections": ["RU"],
            "forbidDirectByDirection": {"RU": False},
            "subscriptions": [{"id": "SUBP", "name": "SubP", "url": "https://sub.example.com/p", "enabled": True}],
        }
        mh_prov = mod.build_mihomo_config(prov_state, raw_nodes_by_sub=None, mobile=False)
        if '  - name: "VPN РФ Авто"\n    type: url-test\n    hidden: true\n    use: [vpn_0]\n    proxies:\n      - REJECT' not in mh_prov:
            print("[FAIL] Gate B25: mihomo proxy-providers VPN РФ Авто missing REJECT fallback when forbid_d=False", file=sys.stderr)
            ok = False

        # 5. Keyed liveness_cache.json stores distinct tcpSets across different profiles
        with tempfile.TemporaryDirectory(prefix="shytokryto_b25_live_") as td:
            sup = pathlib.Path(td) / "support"
            sup.mkdir(parents=True, exist_ok=True)
            env = {k: v for k, v in os.environ.items() if k != "SHYTOKRYTO_SKIP_TCP_PROBE"}
            env["SHYTOKRYTO_SANDBOX_DIR"] = td
            c1 = sup / "p1.json"
            c2 = sup / "p2.json"
            o1 = sup / "o1.json"
            o2 = sup / "o2.json"
            shared_cache = sup / "provider_cache.json"
            (sup / "provider_cache_SUB1.json").write_text(json.dumps([{"name": "DE 1", "type": "vless", "server": "198.51.100.111", "port": 44441, "uuid": DUMMY_UUID}]), encoding="utf-8")
            (sup / "provider_cache_SUB2.json").write_text(json.dumps([{"name": "NL 2", "type": "vless", "server": "198.51.100.112", "port": 44442, "uuid": DUMMY_UUID}]), encoding="utf-8")
            c1.write_text(json.dumps({"routingMode": "vpn_only", "subscriptions": [{"id": "SUB1", "name": "S1", "url": "https://a.example.com/sub", "enabled": True}]}), encoding="utf-8")
            c2.write_text(json.dumps({"routingMode": "vpn_only", "subscriptions": [{"id": "SUB2", "name": "S2", "url": "https://b.example.com/sub", "enabled": True}]}), encoding="utf-8")
            r1 = subprocess.run([sys.executable, str(SUBGEN_SRC), "--config", str(c1), "--cache", str(shared_cache), "--out", str(o1), "--reuse-recent-cache", "180"], env=env, capture_output=True, text=True, timeout=30)
            r2 = subprocess.run([sys.executable, str(SUBGEN_SRC), "--config", str(c2), "--cache", str(shared_cache), "--out", str(o2), "--reuse-recent-cache", "180"], env=env, capture_output=True, text=True, timeout=30)
            lc_path = sup / "liveness_cache.json"
            if r1.returncode != 0 or r2.returncode != 0 or not lc_path.exists():
                print(f"[FAIL] Gate B25: liveness_cache.json not created (rc1={r1.returncode}, rc2={r2.returncode})", file=sys.stderr)
                ok = False
            else:
                lc = json.loads(lc_path.read_text(encoding="utf-8"))
                tcp_sets = lc.get("tcpSets") or {}
                if len(tcp_sets) < 2:
                    print(f"[FAIL] Gate B25: expected >=2 distinct tcpSets in liveness_cache.json, got {tcp_sets}", file=sys.stderr)
                    ok = False

        # 6. vps_ops.py & setup-vps.sh static invariants
        vps_ops_txt = (SUBGEN_SRC.parent / "vps_ops.py").read_text(encoding="utf-8")
        setup_sh_txt = (SUBGEN_SRC.parent / "setup-vps.sh").read_text(encoding="utf-8")
        if "LimitNOFILE=524288" not in vps_ops_txt:
            print("[FAIL] Gate B25: vps_ops.py missing LimitNOFILE=524288 in drop-in", file=sys.stderr)
            ok = False
        for req_k in ("panelPort", "panel3xuiUsername", "panel3xuiPassword", "selfSniEnabled", "sniFallbackEnabled"):
            if f'"{req_k}"' not in vps_ops_txt:
                print(f"[FAIL] Gate B25: vps_ops.py VPS_SECRET_KEYS missing '{req_k}'", file=sys.stderr)
                ok = False
        for fname in ("ru-blocked-ip.srs", "ru-blocked-ip.mrs"):
            if fname not in vps_ops_txt or fname not in setup_sh_txt:
                print(f"[FAIL] Gate B25: NEED_RULES missing '{fname}' in vps_ops.py/setup-vps.sh", file=sys.stderr)
                ok = False
    except Exception as b25_exc:
        print(f"[FAIL] Gate B25 exception: {b25_exc}", file=sys.stderr)
        ok = False
    return ok


def gate_b26_audit_regressions(mod) -> bool:
    """Gate B26: Excluded-nodes dual fallback, IPv6 before sniff, 0-node rule-sets, RU+BY domain>IP order, retracker.local."""
    ok = True
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    try:
        # 1. dual mode where all subscription nodes are excluded must not emit use: []
        excl_state = _base_state()
        excl_nodes = [
            {"name": "🇺🇦 Ukraine Kyiv", "type": "vless", "server": "198.51.100.30", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "ua.example.com"}
        ]
        sb_excl = mod.build_singbox_config(excl_state, excl_nodes, mobile=False)
        mh_excl = mod.build_mihomo_config(excl_state, excl_nodes, mobile=False)
        if "use: []" in mh_excl:
            print("[FAIL] Gate B26: dual mode with all nodes excluded emitted empty use: []", file=sys.stderr)
            ok = False
        rc_se, err_se = run_singbox_check(sb_excl, sb_bin)
        if rc_se != 0:
            print(f"[FAIL] Gate B26: sing-box check failed for all-excluded dual:\n{err_se}", file=sys.stderr)
            ok = False
        rc_me, err_me = run_mihomo_check(mh_excl, mh_bin, prefix="shytokryto_b26_ex_")
        if rc_me != 0:
            print(f"[FAIL] Gate B26: mihomo -t failed for all-excluded dual:\n{err_me}", file=sys.stderr)
            ok = False

        # 2. Mihomo skips ::/0 in sniffer & rejects IPv6 at top of rules
        if "    - ::/0\n" not in mh_excl and "- ::/0" not in mh_excl:
            print("[FAIL] Gate B26: mihomo sniffer.skip-dst-address missing ::/0", file=sys.stderr)
            ok = False
        rules_hdr = "\nrules:\n  # === BLOCK 1: LOCAL & INFRA ===\n  - IP-CIDR6,::/0,REJECT,no-resolve\n"
        if rules_hdr not in mh_excl:
            print("[FAIL] Gate B26: mihomo rules: does not start with IP-CIDR6,::/0,REJECT,no-resolve", file=sys.stderr)
            ok = False

        # 3. 0-node degraded vpn_only emits 0 rule_set / rule-providers
        deg_state = {
            "schemaVersion": 2,
            "routingMode": "vpn_only",
            "enabledDirections": ["RU", "BY", "AZ"],
            "forbidDirectByDirection": {"RU": True, "BY": True, "AZ": True},
            "defaults": {"world": "VPN Авто"},
            "vpnSubUrl": "https://sub.example.com/empty",
        }
        sb_deg = mod.build_singbox_config(deg_state, [], mobile=False)
        mh_deg = mod.build_mihomo_config(deg_state, [], mobile=False)
        if (sb_deg.get("route") or {}).get("rule_set") or "rule-providers:" in mh_deg:
            print("[FAIL] Gate B26: degraded 0-node vpn_only emitted unused rule_set/rule-providers", file=sys.stderr)
            ok = False
        rc_sd, err_sd = run_singbox_check(sb_deg, sb_bin)
        if rc_sd != 0:
            print(f"[FAIL] Gate B26: sing-box check failed for degraded 0-node vpn_only:\n{err_sd}", file=sys.stderr)
            ok = False
        rc_md, err_md = run_mihomo_check(mh_deg, mh_bin, prefix="shytokryto_b26_deg_")
        if rc_md != 0:
            print(f"[FAIL] Gate B26: mihomo -t failed for degraded 0-node vpn_only:\n{err_md}", file=sys.stderr)
            ok = False

        # 4. RU + BY enabledDirections: ALL direction domain rules precede ALL Block 4 IP rules (BY domains before RU TCP IP)
        sample_nodes = [
            {"name": "🇩🇪 DE-1", "type": "vless", "server": "198.51.100.20", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "de.example.com"},
            {"name": "🇷🇺 RU-1", "type": "vless", "server": "198.51.100.21", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "ru.example.com"},
            {"name": "🇧🇾 BY-1", "type": "vless", "server": "198.51.100.22", "port": 443, "uuid": DUMMY_UUID, "tls": "true", "servername": "by.example.com"},
        ]
        rub_state = dict(_base_state(), enabledDirections=["RU", "BY"], forbidDirectByDirection={"RU": True, "BY": True})
        sb_rub = mod.build_singbox_config(rub_state, sample_nodes, mobile=False)
        mh_rub = mod.build_mihomo_config(rub_state, sample_nodes, mobile=False)
        sb_rules = (sb_rub.get("route") or {}).get("rules") or []
        sb_by_dom_idx = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and r.get("rule_set") == ["by-domains"]), None)
        sb_ru_ip_idx = next(
            (
                i for i, r in enumerate(sb_rules)
                if isinstance(r, dict) and r.get("network") == ["tcp"] and "geoip-ru" in (r.get("rule_set") or [])
            ),
            None,
        )
        if sb_by_dom_idx is None or sb_ru_ip_idx is None or sb_by_dom_idx >= sb_ru_ip_idx:
            print(f"[FAIL] Gate B26: sing-box BY domain index ({sb_by_dom_idx}) must precede RU TCP IP ({sb_ru_ip_idx})", file=sys.stderr)
            ok = False
        mh_by_idx = mh_rub.find("RULE-SET,by-domains,")
        mh_ru_ip_idx = mh_rub.find("AND,((NETWORK,tcp),(RULE-SET,geoip-ru,no-resolve)),")
        if mh_by_idx < 0 or mh_ru_ip_idx < 0 or mh_by_idx >= mh_ru_ip_idx:
            print(f"[FAIL] Gate B26: mihomo BY domain pos ({mh_by_idx}) must precede TCP geoip-ru ({mh_ru_ip_idx})", file=sys.stderr)
            ok = False

        # 5. retracker.local maps to 🧲 Торренты BEFORE LAN (.local -> DIRECT) in both cores
        sb_ret_idx = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and "retracker.local" in (r.get("domain") or []) and r.get("outbound") == "🧲 Торренты"), None)
        sb_lan_idx = next((i for i, r in enumerate(sb_rules) if isinstance(r, dict) and "local" in (r.get("domain_suffix") or []) and r.get("outbound") == "DIRECT"), None)
        if sb_ret_idx is None or sb_lan_idx is None or sb_ret_idx >= sb_lan_idx:
            print(f"[FAIL] Gate B26: sing-box retracker.local ({sb_ret_idx}) must precede LAN .local DIRECT ({sb_lan_idx})", file=sys.stderr)
            ok = False
        mh_ret_idx = mh_rub.find("  - DOMAIN,retracker.local,🧲 Торренты\n")
        mh_lan_idx = mh_rub.find("  - DOMAIN-SUFFIX,local,DIRECT\n")
        if mh_ret_idx < 0 or mh_lan_idx < 0 or mh_ret_idx >= mh_lan_idx:
            print(f"[FAIL] Gate B26: mihomo retracker.local ({mh_ret_idx}) must precede .local DIRECT ({mh_lan_idx})", file=sys.stderr)
            ok = False
    except Exception as b26_exc:
        print(f"[FAIL] Gate B26 exception: {b26_exc}", file=sys.stderr)
        ok = False
    return ok


def run_all(all_swift: str | None = None) -> bool:
    """Execute all routing & parser regression gates sequentially with distinct error reporting."""
    if not SUBGEN_SRC.exists():
        return True
    mod = load_subgen_module("shytokryto_subgen_routing")
    swift_txt = all_swift if all_swift is not None else read_all_swift_text()
    gates = (
        gate_3b_mobile_desktop_naming(mod, swift_txt),
        gate_b2_vpn_only_and_fallback(),
        gate_b4_b16_mobile_and_xray(mod),
        gate_b12_media_and_balancer(mod),
        gate_b17_validation_and_torrents(mod),
        gate_b18_defaults_and_limits(mod),
        gate_b19_gaming_and_caddy_titles(mod),
        gate_b20_dzen_parity(mod),
        gate_b21_whitelist_resilience(mod),
        gate_b22_wave_invariants(mod),
        gate_b23_meta_magnit_and_failover(mod),
        gate_b24_rule_toggles(mod),
        gate_b25_stage1_failclosed_liveness_and_vps(mod),
        gate_b26_audit_regressions(mod),
    )
    ok = all(gates)
    if ok:
        print("[OK] Regression gates passed (routing/schema/failover B2..B26 clean)")
    return ok


if __name__ == "__main__":
    raise SystemExit(0 if run_all() else 1)
