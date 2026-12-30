#!/usr/bin/env python3
"""Full mode x platform x direction routing matrix validated by sing-box check & mihomo -t."""

from __future__ import annotations

import concurrent.futures
import re
import sys

from _helpers import (
    DUMMY_HY2,
    DUMMY_PUB,
    DUMMY_UUID,
    find_mihomo,
    find_singbox,
    load_subgen_module,
    run_mihomo_check,
    run_singbox_check,
)


def _matrix_nodes() -> list[dict]:
    return [
        {"name": "🇩🇪 Германия · Франкфурт", "type": "vless", "server": "198.51.100.11", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "de.example.com", "network": "tcp", "flow": "xtls-rprx-vision", "reality-opts": {"public-key": DUMMY_PUB, "short-id": "a1b2"}},
        {"name": "🇳🇱 Нидерланды · Амстердам", "type": "vless", "server": "198.51.100.12", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "nl.example.com", "network": "tcp"},
        {"name": "🇰🇿 Казахстан · Алматы", "type": "vless", "server": "198.51.100.13", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "kz.example.com", "network": "tcp"},
        {"name": "🇷🇺 Россия · Москва", "type": "vless", "server": "198.51.100.14", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "ru.example.com", "network": "tcp"},
        {"name": "🇧🇾 Беларусь · Минск", "type": "vless", "server": "198.51.100.15", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "by.example.com", "network": "tcp"},
        {"name": "🇦🇿 Азербайджан · Баку", "type": "vless", "server": "198.51.100.16", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "az.example.com", "network": "tcp"},
        {"name": "🇩🇪 Германия БС · Обход", "type": "vless", "server": "198.51.100.17", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "bs.example.com", "network": "ws", "ws-opts": {"path": "/ws", "headers": {"Host": "bs.example.com"}}},
        {"name": "🇨🇭 Швейцария P2P", "type": "vless", "server": "198.51.100.18", "port": "443", "uuid": DUMMY_UUID, "tls": "true", "servername": "p2p.example.com", "network": "tcp"},
    ]


def _matrix_state(
    mode: str,
    dirs: list[str],
    forbid_direct: bool,
    strict_ip_lock: bool,
    sni_fallback: bool,
) -> dict:
    return {
        "schemaVersion": 2,
        "routingMode": mode,
        "serverIp": "203.0.113.10",
        "visionPort": 443,
        "xhttpPort": 8443,
        "serverName": "edge.example.com",
        "uuid": DUMMY_UUID,
        "publicKey": DUMMY_PUB,
        "shortId": "a1b2c3d4",
        "hy2Password": DUMMY_HY2,
        "vpsCountryCode": "DE",
        "enabledDirections": dirs,
        "forbidDirectByDirection": {d: forbid_direct for d in ("RU", "BY", "AZ")},
        "strictVpsIpLock": strict_ip_lock,
        "sniFallbackEnabled": sni_fallback,
        "sniFallbackDomain": "dl.google.com",
        "fallbackVisionPort": 8444,
        "vpnSubUrl": "https://sub.example.com/api",
        "rules": [
            {"matchType": "DOMAIN-SUFFIX", "value": "enabled-rule.example.com", "target": "DIRECT", "enabled": True},
            {"matchType": "DOMAIN-SUFFIX", "value": "disabled-rule.example.com", "target": "DIRECT", "enabled": False},
        ],
        "games": [
            {"name": "ActiveGame", "domains": ["activegame.example.com"], "enabled": True},
            {"name": "DisabledGame", "domains": ["disabledgame.example.com"], "enabled": False},
        ],
    }


def run_all() -> bool:
    mod = load_subgen_module()
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    full_nodes = _matrix_nodes()
    no_p2p_nodes = [n for n in full_nodes if "P2P" not in n["name"]]

    cases = [
        ("dual_ru_strict", "dual", ["RU"], True, True, False, full_nodes),
        ("dual_all_dirs_fb", "dual", ["RU", "BY", "AZ"], False, False, True, full_nodes),
        ("vps_only_all", "vps_only", ["RU", "BY"], False, True, True, full_nodes),
        ("vpn_only_no_p2p", "vpn_only", ["RU", "AZ"], True, True, False, no_p2p_nodes),
        ("vpn_only_0_nodes", "vpn_only", ["RU"], True, True, False, []),
    ]

    sb_jobs: list[tuple[str, dict]] = []
    mh_jobs: list[tuple[str, str]] = []

    for label, mode, dirs, forbid_d, ip_lock, sni_fb, nodes in cases:
        st = _matrix_state(mode, dirs, forbid_d, ip_lock, sni_fb)
        for plat_label, mobile, ios in (("desktop", False, False), ("android", True, False), ("ios", True, True)):
            tag = f"{label}_{plat_label}"
            is_deg = label == "vpn_only_0_nodes"
            sb_cfg = mod.build_singbox_config(st, nodes, mobile=mobile, ios=ios)
            mh_yaml = mod.build_mihomo_config(st, nodes, mobile=mobile, ios=ios, degraded_no_nodes=is_deg)

            # Mobile Mihomo must omit unauthenticated local mixed-port: 7890 (prevents SOCKS5 local probing),
            # while desktop Mac retains mixed-port: 7890 for CLI / browsers.
            if mobile:
                assert "\nmixed-port: 7890\n" not in mh_yaml, f"[{tag}] mobile Mihomo must omit unauthenticated mixed-port: 7890"
            else:
                assert "\nmixed-port: 7890\n" in mh_yaml, f"[{tag}] desktop Mihomo missing mixed-port: 7890"

            if "RU" in dirs and not is_deg:
                assert "ru-blocked-ip" in mh_yaml and "RULE-SET,ru-blocked-ip," in mh_yaml, f"[{tag}] missing ru-blocked-ip in Mihomo"
                assert mh_yaml.find("RULE-SET,ru-blocked-ip,") < mh_yaml.find("AND,((NETWORK,tcp),(RULE-SET,geoip-ru,"), (
                    f"[{tag}] ru-blocked-ip must precede TCP geoip-ru in Mihomo"
                )
                sb_rs_tags = [rs.get("tag") for rs in (sb_cfg.get("route", {}).get("rule_set") or []) if isinstance(rs, dict)]
                assert "ru-blocked-ip" in sb_rs_tags, f"[{tag}] missing ru-blocked-ip in sing-box"

            # Structural assertions across every matrix point
            if not is_deg:
                assert "enabled-rule.example.com" in mh_yaml, f"[{tag}] enabled custom rule missing in Mihomo"
                assert "disabled-rule.example.com" not in mh_yaml, f"[{tag}] disabled custom rule leaked into Mihomo"
                assert "activegame.example.com" in mh_yaml, f"[{tag}] enabled game domain missing in Mihomo"
                assert "disabledgame.example.com" not in mh_yaml, f"[{tag}] disabled game domain leaked into Mihomo"

                sb_rules_txt = str(sb_cfg.get("route", {}).get("rules", []))
                assert "enabled-rule.example.com" in sb_rules_txt, f"[{tag}] enabled custom rule missing in sing-box"
                assert "disabled-rule.example.com" not in sb_rules_txt, f"[{tag}] disabled custom rule leaked into sing-box"

            if is_deg:
                assert re.search(r'(?m)^    proxies:\n\s+-\s+"?REJECT"?\s*$', mh_yaml) and "  - MATCH,REJECT\n" in mh_yaml, (
                    f"[{tag}] vpn_only 0-node must fail closed with REJECT"
                )
                assert "203.0.113.10" not in mh_yaml and DUMMY_PUB not in mh_yaml, f"[{tag}] vpn_only leaked VPS fields"

            if label == "vpn_only_no_p2p":
                assert "VPN Торренты" not in mh_yaml, f"[{tag}] torrent preset should be hidden when 0 P2P nodes exist"
                sb_tags = {o["tag"] for o in sb_cfg.get("outbounds", [])}
                assert "VPN Торренты" not in sb_tags, f"[{tag}] sing-box torrent preset should be hidden with 0 P2P nodes"

            sb_jobs.append((tag, sb_cfg))
            mh_jobs.append((tag, mh_yaml))

    ok = True
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        if sb_bin:
            sb_futs = {pool.submit(run_singbox_check, cfg, sb_bin): tag for tag, cfg in sb_jobs}
            for fut, tag in sb_futs.items():
                rc, err = fut.result()
                if rc != 0:
                    print(f"[FAIL] Matrix sing-box check failed ({tag}):\n{err}", file=sys.stderr)
                    ok = False
        if mh_bin:
            mh_futs = {pool.submit(run_mihomo_check, yml, mh_bin, "shytokryto_mat_"): tag for tag, yml in mh_jobs}
            for fut, tag in mh_futs.items():
                rc, out = fut.result()
                if rc != 0:
                    print(f"[FAIL] Matrix mihomo -t failed ({tag}):\n{out}", file=sys.stderr)
                    ok = False

    if ok:
        print(f"[OK] Routing matrix verified ({len(sb_jobs)} sing-box + {len(mh_jobs)} mihomo configs valid across dual/vps_only/vpn_only x desktop/android/ios)")
    return ok


if __name__ == "__main__":
    sys.exit(0 if run_all() else 1)
