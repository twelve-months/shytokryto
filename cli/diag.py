#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""shytokryto v0.1.4 infrastructure diagnostics (RU / EN).

Audits 5 infrastructure groups (without per-profile route/game noise):
  1. mac_system  — Mac daemons, core TUN, Kill Switch (pf), LuLu, file & API security, clock skew
  2. vps_stealth — VPS ports, RF probe, Self-SNI TLS 1.3 + Caddy headers, SSH health, remote profiles
  3. subs_rules  — Multi-subscription reachability, quota/expiry, clean rule-sets sync (.mrs / .srs)
  4. leaks_dns   — External IPv4 vs ISP IP leak, IPv6 block, TUN route, Fake-IP, DoH, localhost
  5. browsers    — Safari hint, Chromium/Gecko privacy policies & WebRTC posture

Supports `--json` (with `id` and `fixActions` for 1-click UI resolution; repairs run via `shytokryto diag --fix [id]`).
Never prints secret values.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import datetime
import email.utils
import hashlib
import ipaddress
import json
import os
import pathlib
import plistlib
import re
import shutil
import socket
import ssl
import stat
import subprocess
import sys
import time
import urllib.parse
import urllib.request

_HERE = pathlib.Path(__file__).resolve().parent
for _mod_dir in (str(_HERE), str(_HERE.parent / "vps")):
    if os.path.isdir(_mod_dir) and _mod_dir not in sys.path:
        sys.path.insert(0, _mod_dir)

from _common import (  # noqa: E402
    CONFIG_DIR,
    CORE_CTL_DIR,
    SUPPORT_DIR,
    VAULT_KEY_PATH,
    _IS_SANDBOXED,
    _REAL_HOME,
    append_ssh_key_if_exists as _append_ssh_key_if_exists,
    detect_cli_lang,
    detect_installed_browsers as _detect_installed_browsers,
    detect_third_party_vpn as _detect_third_party_vpn,
    find_runtime_script,
    has_defined_ssh_host_alias as _has_defined_ssh_host_alias,
    inspect_cli_and_mcp as _inspect_cli_and_mcp,
    resolve_repo_dir,
    ssh_env as _ssh_env,
    ssh_mux_opts as _ssh_mux_opts,
)

DEFAULT_LANG = "ru"

G = "\033[32m"
Y = "\033[33m"
R = "\033[31m"
C = "\033[36m"
B = "\033[1m"
D = "\033[2m"
Z = "\033[0m"

FOREIGN_SNI_SUFFIXES = (
    "microsoft.com", "apple.com", "icloud.com", "cloudflare.com",
    "yahoo.com", "google.com", "gstatic.com", "amazon.com", "amazonaws.com",
    "mozilla.org", "amd.com",
)


def is_foreign_or_missing_sni(sni: str, server_ip: str) -> bool:
    s = (sni or "").strip().lower()
    ip = (server_ip or "").strip().lower()
    if not s or s == ip:
        return True
    return any(s == dom or s.endswith("." + dom) for dom in FOREIGN_SNI_SUFFIXES)


def is_tunnel_desired_on() -> bool:
    p = CORE_CTL_DIR / "desired.json"
    if not p.exists():
        return False
    try:
        return bool(json.loads(p.read_text(encoding="utf-8")).get("enabled", False))
    except Exception:
        return False


def detect_lang(cli_lang=None):
    if cli_lang and str(cli_lang).strip().lower() in ("ru", "en"):
        return str(cli_lang).strip().lower()
    return detect_cli_lang(default=DEFAULT_LANG, check_argv=False)


def load_runtime_secrets() -> dict:
    rt = SUPPORT_DIR / "secrets_runtime.json"
    if rt.exists():
        try:
            obj = json.loads(rt.read_text(encoding="utf-8"))
            if isinstance(obj, dict):
                return obj
        except Exception:
            pass
    return {}


def resolve_runtime_context(ip_arg, sni_arg, sub_arg):
    sec = load_runtime_secrets()
    ctx = {
        "ip": (ip_arg or "").strip(),
        "sni": (sni_arg or "").strip(),
        "sub_host": (sub_arg or "").strip(),
        "routing_mode": "dual",
        "core_engine": "mihomo",
        "vps_cc": "DE",
        "enabled_dirs": [],
        "forbid_by_dir": {"RU": True, "BY": True, "AZ": True},
        "vision_port": 443,
        "xhttp_port": 8443,
        "fallback_vision_port": 8444,
        "self_sni_enabled": True,
        "sni_fallback_enabled": False,
        "sni_fallback_domain": "dl.google.com",
        "transport": "tcp",
        "has_hy2": False,
        "lan_bypass": True,
        "remote_url": "",
        "remote_mihomo_url": "",
        "remote_token": "",
        "ssh_target": "",
        "ssh_key": "",
        "clash_api_secret": str(sec.get("clashApiSecret") or "").strip(),
        "subs": [],
    }
    state_p = SUPPORT_DIR / "config_state.json"
    if state_p.exists():
        try:
            d = json.loads(state_p.read_text(encoding="utf-8"))
            ctx["ip"] = ctx["ip"] or str(d.get("serverIp") or "").strip()
            ctx["sni"] = ctx["sni"] or str(d.get("serverName") or "").strip()
            ctx["ssh_target"] = str(d.get("sshTarget") or "").strip()
            ctx["ssh_key"] = str(d.get("sshKeyPath") or "").strip()
            if d.get("coreEngine") in ("sing-box", "mihomo"):
                ctx["core_engine"] = str(d["coreEngine"])
            cc = str(d.get("vpsCountryCode") or "").strip().upper()
            if len(cc) == 2 and cc.isalpha():
                ctx["vps_cc"] = cc
            ctx["vision_port"] = int(str(d.get("visionPort") or d.get("serverPort") or "443").strip() or "443")
            ctx["xhttp_port"] = int(str(d.get("xhttpPort") or "8443").strip() or "8443")
            ctx["fallback_vision_port"] = int(str(d.get("fallbackVisionPort") or "8444").strip() or "8444")
            ctx["self_sni_enabled"] = bool(d.get("selfSniEnabled", True))
            ctx["sni_fallback_enabled"] = bool(d.get("sniFallbackEnabled", False))
            ctx["sni_fallback_domain"] = str(d.get("sniFallbackDomain") or "dl.google.com").strip() or "dl.google.com"
            if not ctx["self_sni_enabled"]:
                ctx["sni"] = str(d.get("foreignSniDomain") or ctx["sni"] or "www.microsoft.com").strip()
            ctx["transport"] = str(d.get("transport") or "tcp").strip().lower()
            ctx["has_hy2"] = ctx["self_sni_enabled"] and bool(str(sec.get("hy2Password") or d.get("hy2Password") or "").strip())

            # Active profile (Schema v2) or legacy root fallback
            profs = d.get("profiles") if isinstance(d.get("profiles"), list) else []
            act_id = str(d.get("activeProfileId") or "")
            prof = next((p for p in profs if isinstance(p, dict) and str(p.get("id") or "") == act_id), None)
            if prof is None and profs:
                prof = profs[0] if isinstance(profs[0], dict) else None
            src = prof if prof is not None else d

            if src.get("routingMode") in ("dual", "vps_only", "vpn_only"):
                ctx["routing_mode"] = str(src["routingMode"])
            ctx["lan_bypass"] = bool(src.get("lanBypass", True))
            if isinstance(src.get("enabledDirections"), list):
                ctx["enabled_dirs"] = [str(x).upper() for x in src["enabledDirections"]]
            elif d.get("secondaryCountryCode") in ("RU", "BY"):
                ctx["enabled_dirs"] = [str(d["secondaryCountryCode"])]
            fd_map = src.get("forbidDirectByDirection") if isinstance(src.get("forbidDirectByDirection"), dict) else {}
            ctx["forbid_by_dir"] = {
                dc: bool(fd_map.get(dc, fd_map.get(dc.lower(), True)))
                for dc in ("RU", "BY", "AZ")
            }

            tok_map = sec.get("remoteSubTokensByProfileId") if isinstance(sec.get("remoteSubTokensByProfileId"), dict) else {}
            pid = str(src.get("id") or act_id or "").strip()
            tok = str(tok_map.get(pid) or src.get("remoteSubToken") or "").strip()
            ctx["remote_token"] = tok
            if ctx["self_sni_enabled"] and ctx["sni"] and ctx["sni"] != ctx["ip"] and tok:
                ctx["remote_url"] = f"https://{ctx['sni']}/sub-{tok}/sing-box.json"
                ctx["remote_mihomo_url"] = f"https://{ctx['sni']}/sub-{tok}/mihomo.yaml"
            elif ctx["self_sni_enabled"]:
                ctx["remote_url"] = str(sec.get("remoteSingBoxUrl") or d.get("remoteSingBoxUrl") or "").strip()
                if "/sing-box.json" in ctx["remote_url"]:
                    ctx["remote_mihomo_url"] = ctx["remote_url"].replace("/sing-box.json", "/mihomo.yaml")

            sub_urls_map = sec.get("subUrlsById") if isinstance(sec.get("subUrlsById"), dict) else {}
            raw_subs = d.get("subscriptions") if isinstance(d.get("subscriptions"), list) else []
            allowed_ids = {str(x) for x in (src.get("enabledSubscriptionIds") or [])}
            parsed_subs = []
            for s in raw_subs:
                if not isinstance(s, dict):
                    continue
                sid = str(s.get("id") or "")
                enabled = bool(s.get("enabled", True)) and (not allowed_ids or sid in allowed_ids)
                url = str(sub_urls_map.get(sid) or s.get("url") or "").strip()
                if not url and len(raw_subs) == 1:
                    url = str(sec.get("vpnSubUrl") or d.get("vpnSubUrl") or "").strip()
                parsed_u = urllib.parse.urlparse(url)
                host = parsed_u.hostname or ""
                if enabled and host:
                    port = parsed_u.port or (443 if parsed_u.scheme == "https" else 80)
                    parsed_subs.append({"id": sid, "name": str(s.get("name") or host), "host": host, "port": port})
            if not raw_subs and not parsed_subs:
                leg_url = str(sec.get("vpnSubUrl") or d.get("vpnSubUrl") or "").strip()
                parsed_leg = urllib.parse.urlparse(leg_url)
                leg_host = parsed_leg.hostname or ""
                if leg_host:
                    leg_port = parsed_leg.port or (443 if parsed_leg.scheme == "https" else 80)
                    parsed_subs.append({"id": "legacy", "name": leg_host, "host": leg_host, "port": leg_port})
            ctx["subs"] = parsed_subs
            if not ctx["sub_host"] and parsed_subs:
                ctx["sub_host"] = parsed_subs[0]["host"]
        except Exception:
            pass
    return ctx


def run(cmd, t=6, env=None):
    try:
        return subprocess.run(cmd, text=True, capture_output=True, timeout=t, env=env)
    except Exception as e:
        return subprocess.CompletedProcess(cmd, 1, "", str(e))


def tcp_ok(host, port, t=3, attempts=2):
    for i in range(max(1, attempts)):
        try:
            with socket.create_connection((host, port), timeout=t):
                return True
        except Exception:
            if i + 1 < attempts:
                time.sleep(0.25)
    return False


def find_bin(name):
    for p in (f"/opt/homebrew/bin/{name}", f"/usr/local/bin/{name}"):
        if os.path.exists(p):
            return p
    return shutil.which(name) or ""


def check_clock_skew():
    r_sntp = run(["sntp", "-t", "3", "time.apple.com"], 4)
    if r_sntp.returncode == 0 and r_sntp.stdout:
        m = re.search(r"([+-]?\d+\.\d+)\s+\+/-", r_sntp.stdout)
        if m:
            try:
                return int(round(abs(float(m.group(1)))))
            except Exception:
                pass
    date_urls = (
        "https://freedns.controld.com/p0",
        "https://sky.rethinkdns.com/dns-query",
        "http://captive.apple.com/hotspot-detect.html",
        "https://www.apple.com",
    )
    for url in date_urls:
        try:
            req = urllib.request.Request(url, method="HEAD", headers={"User-Agent": "shytokryto/0.1.4"})
            with urllib.request.urlopen(req, timeout=3.5) as resp:
                dh = resp.headers.get("Date")
        except urllib.error.HTTPError as he:
            dh = he.headers.get("Date") if he.headers else None
        except Exception:
            dh = None
        if dh:
            try:
                srv_dt = email.utils.parsedate_to_datetime(dh)
                if srv_dt.tzinfo is None:
                    srv_dt = srv_dt.replace(tzinfo=datetime.timezone.utc)
                now_dt = datetime.datetime.now(datetime.timezone.utc)
                return int(round(abs((now_dt - srv_dt).total_seconds())))
            except Exception:
                continue
    for url in date_urls[:2]:
        r_hdr = run(["curl", "-4", "-sSI", "--max-time", "4", url], 6)
        for ln in (r_hdr.stdout or "").splitlines():
            if ln.lower().startswith("date:"):
                try:
                    dh = ln.split(":", 1)[1].strip()
                    srv_dt = email.utils.parsedate_to_datetime(dh)
                    if srv_dt.tzinfo is None:
                        srv_dt = srv_dt.replace(tzinfo=datetime.timezone.utc)
                    now_dt = datetime.datetime.now(datetime.timezone.utc)
                    return int(round(abs((now_dt - srv_dt).total_seconds())))
                except Exception:
                    pass
    return None


def humanize_net_error(lang, err_raw="", status=0):
    t = lambda ru, en: en if lang == "en" else ru
    code = int(status or 0)
    low = str(err_raw or "").strip().lower()
    if code == 404:
        return t("Профиль ещё не создан на VPS (404)", "Profile not yet created on VPS (404)")
    if code in (401, 403):
        return t(f"Доступ к профилю на VPS отклонён ({code})", f"VPS profile access denied ({code})")
    if code >= 500:
        return t(f"Сервер VPS ответил ошибкой HTTP {code}", f"VPS returned HTTP {code}")
    if any(k in low for k in ("invalid json", "expecting value", "empty outbounds", "invalid yaml")):
        return t("Отдан неверный формат конфига (нужен sing-box JSON)", "Invalid profile format returned (expected sing-box JSON)")
    if any(k in low for k in ("certificate", "cert", "verify failed", "ssl certificate")):
        return t("Ошибка TLS-сертификата на домене VPS", "TLS certificate error on VPS domain")
    if any(k in low for k in ("timed out", "timeout", "operation timed out", "handshake", "tls")):
        return t("Истекло время TLS-подключения к VPS (SNI или порт 443 заблокирован)", "TLS handshake to VPS timed out (SNI or port 443 blocked)")
    if any(k in low for k in ("name resolution", "could not resolve", "nodename", "dns")):
        return t("Домен VPS не резолвится по DNS", "VPS domain DNS lookup failed")
    if any(k in low for k in ("connection refused", "failed to connect", "refused")):
        return t("VPS отклонил подключение к порту 443 (проверь Caddy)", "VPS refused port 443 connection (check Caddy)")
    if code > 0:
        return t(f"Ошибка сервера HTTP {code}", f"Server returned HTTP {code}")
    return t("Не удалось подключиться к VPS по HTTPS", "Could not connect to VPS over HTTPS")


def _curl_fetch_with_status(url, user_agent, expected_ip="", timeout_s=6):
    host = urllib.parse.urlsplit(url).hostname or ""
    cmd = ["curl", "-4", "--http1.1", "-sS", "-w", "\n%{http_code}", "--max-time", str(timeout_s), "-A", user_agent]
    if expected_ip and host and not re.match(r"^\d+\.\d+\.\d+\.\d+$", host):
        cmd.extend(["--resolve", f"{host}:443:{expected_ip}"])
    cmd.append(url)
    http_code, body, err_txt = 0, "", ""
    for attempt in range(2):
        res = run(cmd, int(timeout_s) + 2)
        raw_out = res.stdout or ""
        body, _, code_str = raw_out.rpartition("\n")
        try:
            http_code = int(code_str.strip()) if code_str.strip().isdigit() else 0
        except Exception:
            http_code = 0
        err_txt = res.stderr or ""
        if http_code != 0 and http_code < 500:
            break
        if attempt == 0:
            time.sleep(0.4)
    return http_code, body, err_txt


def check_remote_profile_health(remote_url, remote_mihomo_url="", expected_ip="", lang="ru", self_sni_enabled=True, routing_mode="dual"):
    if not remote_url:
        return None
    t = lambda ru, en: en if lang == "en" else ru
    try:
        code, body, err_txt = _curl_fetch_with_status(remote_url, "SFA/1.14.7", expected_ip=expected_ip, timeout_s=6)
        if code != 200:
            return (code, humanize_net_error(lang, err_txt, code), False, "")
        try:
            data = json.loads(body)
        except Exception:
            return (200, humanize_net_error(lang, "invalid json", 200), False, "")
        outs = len(data.get("outbounds") or []) if isinstance(data, dict) else 0
        if outs <= 0:
            return (200, humanize_net_error(lang, "empty outbounds", 200), False, "")
        audit_issues = []
        dns_obj = data.get("dns") or {}
        if dns_obj.get("reverse_mapping") is not True:
            audit_issues.append(t("DNS без reverse_mapping", "DNS missing reverse_mapping"))
        dns_srvs = {s.get("tag"): s for s in (dns_obj.get("servers") or []) if isinstance(s, dict)}
        if routing_mode != "direct" and (
            not str((dns_srvs.get("dns-controld") or {}).get("detour") or "").strip()
            or not str((dns_srvs.get("dns-rethink") or {}).get("detour") or "").strip()
        ):
            audit_issues.append(t("DoH без туннеля", "DoH missing detour"))
        elif routing_mode == "dual":
            cd_det = str((dns_srvs.get("dns-controld") or {}).get("detour") or "")
            rk_det = str((dns_srvs.get("dns-rethink") or {}).get("detour") or "")
            if cd_det == rk_det or "VPS" not in rk_det:
                audit_issues.append(t("DoH резерв должен идти через VPS", "DoH fallback should detour via VPS"))
        dns_rules_l = dns_obj.get("rules") or []
        real_ip_dns_sufs = set()
        real_ip_dns_doms = set()

        def _collect_dns_real_ip(dr):
            if not isinstance(dr, dict):
                return
            for ds in (dr.get("domain_suffix") or []):
                real_ip_dns_sufs.add(str(ds).lower())
            for dm in (dr.get("domain") or []):
                real_ip_dns_doms.add(str(dm).lower())
            for sub_r in (dr.get("rules") or []):
                _collect_dns_real_ip(sub_r)

        for dr in dns_rules_l:
            if isinstance(dr, dict) and dr.get("server") != "dns-fakeip":
                _collect_dns_real_ip(dr)
        if "push.apple.com" not in real_ip_dns_sufs or "mtalk.google.com" not in real_ip_dns_sufs:
            audit_issues.append(t("Push APNs/FCM без Real-IP DNS", "Push APNs/FCM missing Real-IP DNS"))
        if "ot.io.mi.com" not in real_ip_dns_sufs:
            audit_issues.append(t("MIIO ot.io.mi.com без Real-IP DNS", "MIIO ot.io.mi.com missing Real-IP DNS"))
        if not any(isinstance(dr, dict) and dr.get("server") == "dns-local" and "in-addr.arpa" in (dr.get("domain_suffix") or []) for dr in dns_rules_l):
            audit_issues.append(t("in-addr.arpa PTR не направлен в dns-local", "in-addr.arpa PTR missing dns-local rule"))
        if (data.get("route") or {}).get("default_domain_resolver") != "dns-local":
            audit_issues.append(t("default_domain_resolver не равен dns-local", "default_domain_resolver must be dns-local"))
        rem_host = (urllib.parse.urlsplit(str(remote_url or "")).hostname or "").strip().lower().rstrip(".")
        if rem_host and not re.match(r"^\d+\.\d+\.\d+\.\d+$", rem_host) and ":" not in rem_host and rem_host not in real_ip_dns_doms:
            audit_issues.append(t("домен VPS отсутствует в Real-IP DNS", "VPS host missing from Real-IP DNS"))
        if "clash_api" in (data.get("experimental") or {}):
            audit_issues.append(t("лишний clash_api в мобильном профиле", "clash_api leaked into mobile profile"))
        rules_l = (data.get("route") or {}).get("rules") or []
        if not any("googlevideo.com" in (r.get("domain_suffix") or []) for r in rules_l if isinstance(r, dict)):
            audit_issues.append(t("нет правила googlevideo", "missing googlevideo rule"))
        if not any("91.105.192.0/23" in (r.get("ip_cidr") or []) for r in rules_l if isinstance(r, dict)):
            audit_issues.append(t("нет подсети Telegram 91.105.192.0/23", "missing Telegram 91.105.192.0/23 CIDR"))
        if not any("66.22.192.0/18" in (r.get("ip_cidr") or []) for r in rules_l if isinstance(r, dict)):
            audit_issues.append(t("нет подсети Discord Voice 66.22.192.0/18", "missing Discord Voice 66.22.192.0/18 CIDR"))
        idx_v6_r = next((i for i, r in enumerate(rules_l) if isinstance(r, dict) and r.get("ip_version") == 6 and r.get("action") == "reject"), -1)
        idx_tun_r = next((i for i, r in enumerate(rules_l) if isinstance(r, dict) and "172.19.0.0/30" in (r.get("ip_cidr") or []) and r.get("action") == "reject"), -1)
        idx_priv_r = next((i for i, r in enumerate(rules_l) if isinstance(r, dict) and r.get("ip_is_private") is True), -1)
        if idx_v6_r < 0 or (idx_priv_r >= 0 and idx_v6_r >= idx_priv_r):
            audit_issues.append(t("ip_version 6 reject ниже ip_is_private", "ip_version 6 reject placed below ip_is_private"))
        if idx_tun_r < 0 or (idx_priv_r >= 0 and idx_tun_r >= idx_priv_r):
            audit_issues.append(t("нет блокировки loopback TUN 172.19.0.0/30 до ip_is_private", "missing 172.19.0.0/30 TUN loopback reject before ip_is_private"))
        if not any(isinstance(r, dict) and r.get("outbound") == "DIRECT" and {"255.255.255.255/32", "224.0.0.0/4"}.issubset(set(r.get("ip_cidr") or [])) for r in rules_l):
            audit_issues.append(t("нет DIRECT-правила broadcast/multicast для LAN/Mi Home", "missing DIRECT broadcast/multicast route rule"))
        mi_rule = next((r for r in rules_l if isinstance(r, dict) and "io.mi.com" in (r.get("domain_suffix") or [])), None)
        mi_out = str((mi_rule or {}).get("outbound") or "")
        if not mi_rule or mi_out in ("", "🌍 Мир", "Весь мир"):
            audit_issues.append(t("Mi Home не настроен на 1-хоп маршрут", "Mi Home not routed via 1-hop"))
        world_sel = next((o for o in (data.get("outbounds") or []) if isinstance(o, dict) and o.get("tag") in ("Весь мир", "🌍 Мир")), {})
        world_def = str(world_sel.get("default") or "")
        idx_quic = next((i for i, r in enumerate(rules_l) if isinstance(r, dict) and r.get("protocol") == ["quic"] and r.get("action") == "reject"), -1)
        yt_thumb_idx, yt_thumb_rule = next(
            ((i, r) for i, r in enumerate(rules_l) if isinstance(r, dict) and {"ytimg.com", "ggpht.com", "static-cdn.jtvnw.net", "pbs.twimg.com", "cdn.discordapp.com", "i.scdn.co", "mzstatic.com"}.issubset(set(r.get("domain_suffix") or []))),
            (-1, None),
        )
        if world_def != "DIRECT" and routing_mode in ("dual", "vpn_only"):
            if yt_thumb_idx < 0 or (idx_quic >= 0 and yt_thumb_idx <= idx_quic) or str((yt_thumb_rule or {}).get("outbound") or "") != "VPN Авто":
                audit_issues.append(t("Статика CDN (ytimg/ggpht/jtvnw/twimg/discord/scdn/mzstatic) должна идти через VPN Авто ниже QUIC REJECT", "Static media CDNs (ytimg/ggpht/jtvnw/twimg/discord/scdn/mzstatic) must route via VPN Auto below QUIC REJECT"))
        elif world_def != "DIRECT" and routing_mode == "vps_only":
            if yt_thumb_idx < 0 or (idx_quic >= 0 and yt_thumb_idx <= idx_quic) or "VPS" not in str((yt_thumb_rule or {}).get("outbound") or ""):
                audit_issues.append(t("Статика CDN (ytimg/ggpht/jtvnw/twimg/discord/scdn/mzstatic) должна идти через VPS ниже QUIC REJECT", "Static media CDNs (ytimg/ggpht/jtvnw/twimg/discord/scdn/mzstatic) must route via VPS below QUIC REJECT"))
        if routing_mode in ("dual", "vps_only") and "VPS" in world_def:
            idx_gem = next((i for i, r in enumerate(rules_l) if isinstance(r, dict) and "robinfrontend-pa.googleapis.com" in (r.get("domain_suffix") or [])), -1)
            if idx_quic >= 0 and (idx_gem < 0 or idx_gem >= idx_quic):
                audit_issues.append(t("Gemini Live HTTP/3 ниже QUIC REJECT", "Gemini Live HTTP/3 placed below QUIC REJECT"))
            is_direct_vps = world_def.startswith("VPS") and "→ VPS" not in world_def
            if is_direct_vps:
                idx_gph = next((i for i, r in enumerate(rules_l) if isinstance(r, dict) and {"photos.google.com", "googleusercontent.com", "cdninstagram.com"}.issubset(set(r.get("domain_suffix") or []))), -1)
                if idx_quic >= 0 and (idx_gph < 0 or idx_gph >= idx_quic):
                    audit_issues.append(t("Google Фото / медиа HTTP/3 ниже QUIC REJECT при прямом VPS", "Google Photos / media HTTP/3 placed below QUIC REJECT on direct VPS"))
            else:
                idx_gph_above = next(
                    (
                        i for i, r in enumerate(rules_l)
                        if isinstance(r, dict)
                        and (idx_quic < 0 or i < idx_quic)
                        and ("photos.google.com" in (r.get("domain_suffix") or []) or "cdninstagram.com" in (r.get("domain_suffix") or []))
                    ),
                    -1,
                )
                idx_gph_below = next(
                    (
                        i for i, r in enumerate(rules_l)
                        if isinstance(r, dict)
                        and idx_quic >= 0
                        and i > idx_quic
                        and {"photos.google.com", "cdninstagram.com"}.issubset(set(r.get("domain_suffix") or []))
                    ),
                    -1,
                )
                if idx_gph_above >= 0 or (idx_quic >= 0 and idx_gph_below <= idx_quic):
                    audit_issues.append(t("Google Фото / Instagram не должны идти HTTP/3 поверх 2-хоп цепочки", "Google Photos / Instagram should sit below QUIC REJECT on 2-hop chain"))
        has_wa_tcp = any(
            isinstance(r, dict)
            and r.get("network") == ["tcp"]
            and 5222 in (r.get("port") or [])
            for r in rules_l
        )
        has_wa_udp_non443 = any(
            isinstance(r, dict)
            and r.get("type") == "logical"
            and r.get("mode") == "and"
            and any(isinstance(sr, dict) and "157.240.0.0/16" in (sr.get("ip_cidr") or []) for sr in (r.get("rules") or []))
            and any(isinstance(sr, dict) and sr.get("network") == ["udp"] for sr in (r.get("rules") or []))
            and any(isinstance(sr, dict) and sr.get("port") == [443] and sr.get("invert") is True for sr in (r.get("rules") or []))
            for r in rules_l
        )
        has_wa_unscoped = any(
            isinstance(r, dict)
            and r.get("type") != "logical"
            and "157.240.0.0/16" in (r.get("ip_cidr") or [])
            and not (r.get("network") == ["tcp"] and r.get("port") == [5222])
            for r in rules_l
        )
        if has_wa_unscoped or not has_wa_tcp or not has_wa_udp_non443:
            audit_issues.append(t("WhatsApp CIDR 157.240.0.0/16 должен быть ограничен TCP/5222 и UDP!=443", "WhatsApp CIDR 157.240.0.0/16 must be scoped to TCP/5222 and UDP!=443"))
        for uo in (data.get("outbounds") or []):
            if isinstance(uo, dict) and uo.get("type") == "urltest" and uo.get("interrupt_exist_connections") is not False:
                audit_issues.append(t(f"у группы {uo.get('tag')} не задан interrupt_exist_connections: false", f"urltest group {uo.get('tag')} missing interrupt_exist_connections: false"))
                break
        route_ports = {
            int(p)
            for r in rules_l
            if isinstance(r, dict)
            for p in (r.get("port") or [])
            if isinstance(p, int)
        }
        if not {5222, 5223, 5228}.issubset(route_ports):
            audit_issues.append(t("нет TCP-правил Push/звонков (5222/5223/5228)", "missing Push/VoIP TCP ports (5222/5223/5228)"))
        if any(
            isinstance(r, dict)
            and any(tag in (r.get("rule_set") or []) for tag in ("geoip-ru", "geoip-by", "geoip-az"))
            and not r.get("port")
            and r.get("network") != ["tcp"]
            for r in rules_l
        ):
            audit_issues.append(t("sing-box geoip-ru/by/az не ограничен TCP (перехватывает P2P UDP звонков)", "sing-box geoip-ru/by/az not scoped to TCP (hijacks P2P UDP calls)"))
        if not any(
            isinstance(r, dict) and r.get("network") == ["udp"] and set(r.keys()) <= {"network", "outbound", "action"}
            for r in rules_l
        ):
            audit_issues.append(t("sing-box без фоллбека NETWORK,udp в Звонки Авто", "sing-box missing fallback udp rule to Звонки Авто"))

        def _count_comm_outbounds(cfg_obj: dict) -> int:
            obs_cnt = sum(
                1 for o in (cfg_obj.get("outbounds") or [])
                if isinstance(o, dict)
                and str(o.get("type") or "") in ("vless", "vmess", "trojan", "hysteria2", "tuic", "shadowsocks", "anytls", "socks", "http")
                and str(o.get("tag") or "") not in ("VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)", "VPN Ручной → VPS")
                and not str(o.get("tag") or "").startswith(("VPS ", "VPN Авто → VPS", "VPN Ручной → VPS", "VPN → VPS"))
            )
            eps_cnt = sum(
                1 for ep in (cfg_obj.get("endpoints") or [])
                if isinstance(ep, dict) and str(ep.get("type") or "") == "wireguard"
            )
            return obs_cnt + eps_cnt

        comm_cnt = _count_comm_outbounds(data)
        ob_by_tag = {str(o.get("tag") or ""): o for o in (data.get("outbounds") or []) if isinstance(o, dict)}
        wl_re = re.compile(r"(?i)\bwhite[\s_-]?list\d*\b|бел[ыо][ейх]\s*спис|\bбс\d*\b|\bwl\d*\b|\bобход\b|\bcdn[\s_-]?обход")
        ru_excl_re = re.compile(r"(?i)Россия|Russia|Москва|Moscow|Санкт-Петербург|Saint[\s-]?Petersburg|\bSPB\b|Новосибирск|Екатеринбург|Казань|俄罗斯|🇷🇺|\bRU\b")
        has_tcp_normal_non_ru = any(
            isinstance(o, dict)
            and str(o.get("type") or "") in ("vless", "vmess", "trojan", "shadowsocks", "anytls", "socks", "http")
            and str(o.get("tag") or "") not in ("VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)", "VPN Ручной → VPS")
            and not str(o.get("tag") or "").startswith(("VPS ", "VPN Авто → VPS", "VPN Ручной → VPS", "VPN → VPS"))
            and not wl_re.search(str(o.get("tag") or ""))
            and not ru_excl_re.search(str(o.get("tag") or ""))
            for o in (data.get("outbounds") or [])
        )
        calls_auto_ob = ob_by_tag.get("Звонки Авто")
        if routing_mode == "dual":
            if comm_cnt < 1:
                audit_issues.append(t("мобильный профиль не получил узлы VPN-подписок (повтори vps sync)", "mobile profile missing VPN subscription nodes (run vps sync)"))
            if not calls_auto_ob:
                audit_issues.append(t("нет автогруппы Звонки Авто", "missing Звонки Авто auto group"))
            elif any("→ VPS" in str(x) for x in (calls_auto_ob.get("outbounds") or [])):
                audit_issues.append(t("в Звонки Авто попал 2-хоповый чейн", "2-hop chain inside Звонки Авто"))
            chain_ob = ob_by_tag.get("VPN Авто → VPS")
            if chain_ob and has_tcp_normal_non_ru:
                for cm in (chain_ob.get("outbounds") or []):
                    cm_ob = ob_by_tag.get(str(cm)) or {}
                    det_tag = str(cm_ob.get("detour") or cm)
                    if str((ob_by_tag.get(det_tag) or {}).get("type") or "") in ("hysteria2", "tuic"):
                        audit_issues.append(t("UDP-узел (Hysteria2/TUIC) попал в 2-хоповую цепочку VPN Авто → VPS", "UDP node (hysteria2/tuic) leaked into VPN Auto -> VPS chain"))
                        break
        if calls_auto_ob and routing_mode in ("dual", "vpn_only") and has_tcp_normal_non_ru:
            for cm in (calls_auto_ob.get("outbounds") or []):
                cm_s = str(cm)
                if cm_s == "VPS (Hysteria2)" or str((ob_by_tag.get(cm_s) or {}).get("type") or "") in ("hysteria2", "tuic"):
                    audit_issues.append(t("UDP-узел (Hysteria2/TUIC) попал в Звонки Авто", "UDP node (hysteria2/tuic) leaked into Звонки Авто"))
                    break
        tor_sel = ob_by_tag.get("Торренты") or ob_by_tag.get("🧲 Торренты")
        if not tor_sel or any(x in (tor_sel.get("outbounds") or []) for x in ("VPS", "VPN Авто", "VPN Ручной", "VPN Игры", "VPN Игры Авто")):
            audit_issues.append(t("категория Торренты должна разрешать только VPN Торренты Авто/VPN Торренты/REJECT/DIRECT", "Torrents category must only allow VPN Torrents Auto/VPN Torrents/REJECT/DIRECT"))
        if not (routing_mode == "vpn_only" and comm_cnt < 1):
            tor_out_tags = ("Торренты", "🧲 Торренты")
            has_tor_proto = any(isinstance(r, dict) and r.get("protocol") == ["bittorrent"] and r.get("outbound") in tor_out_tags for r in rules_l)
            has_tor_pkg = any(isinstance(r, dict) and "ru.yourok.torrserve" in (r.get("package_name") or []) and r.get("outbound") in tor_out_tags for r in rules_l)
            has_tor_pkg_re = any(isinstance(r, dict) and bool(r.get("package_name_regex")) and r.get("outbound") in tor_out_tags for r in rules_l)
            has_tor_dom = any(isinstance(r, dict) and "router.bittorrent.com" in (r.get("domain_suffix") or []) and r.get("outbound") in tor_out_tags for r in rules_l)
            has_tor_port = any(isinstance(r, dict) and r.get("port_range") == ["6881:6999"] and r.get("outbound") in tor_out_tags for r in rules_l)
            if not (has_tor_proto and has_tor_pkg and has_tor_pkg_re and has_tor_dom and has_tor_port):
                audit_issues.append(
                    t(
                        "Android/ТВ sing-box.json должен содержать все 6 слоёв защиты от торрентов (protocol, package_name, package_name_regex, DHT/трекеры, порты 6881:6999)",
                        "Android/TV sing-box.json missing full torrent leak protection layers (protocol, package_name, package_name_regex, DHT/trackers, ports 6881:6999)",
                    )
                )
        tor_re = re.compile(r"(?i)\b(?:torrent|p2p)\b|торрент")
        has_non_torrent_comm = any(
            isinstance(o, dict)
            and str(o.get("type") or "") in ("vless", "vmess", "trojan", "hysteria2", "tuic", "shadowsocks", "anytls", "socks", "http")
            and str(o.get("tag") or "") not in ("VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)", "VPN Ручной → VPS")
            and not str(o.get("tag") or "").startswith(("VPS ", "VPN Авто → VPS", "VPN Ручной → VPS", "VPN → VPS"))
            and not tor_re.search(str(o.get("tag") or ""))
            for o in (data.get("outbounds") or [])
        ) or any(
            isinstance(ep, dict) and str(ep.get("type") or "") == "wireguard" and not tor_re.search(str(ep.get("tag") or ""))
            for ep in (data.get("endpoints") or [])
        )
        if has_non_torrent_comm:
            for non_tor_grp in (
                "VPN Быстрый Авто", "VPN Резерв Авто", "VPN (БС) Авто", "VPN Белые списки Авто",
                "VPN Ручной", "VPN Игры", "VPN Игры Авто", "VPN Авто (VPS)", "Звонки Авто",
                "VPN РФ", "VPN РБ", "VPN АЗ", "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто",
                "VPN Россия", "VPN Беларусь", "VPN Азербайджан", "VPN Россия Авто", "VPN Беларусь Авто", "VPN Азербайджан Авто",
            ):
                grp_ob = ob_by_tag.get(non_tor_grp)
                if grp_ob and any(tor_re.search(str(m)) for m in (grp_ob.get("outbounds") or [])):
                    audit_issues.append(t(f"Torrent/P2P-узел попал в {non_tor_grp}", f"Torrent/P2P node leaked into {non_tor_grp}"))
                    break
        fast_auto_ob = ob_by_tag.get("VPN Быстрый Авто")
        if routing_mode in ("dual", "vpn_only"):
            if routing_mode == "vpn_only" and comm_cnt < 1:
                audit_issues.append(t("мобильный профиль не получил узлы VPN-подписок (повтори vps sync)", "mobile profile missing VPN subscription nodes (run vps sync)"))
            fast_members = set((fast_auto_ob or {}).get("outbounds") or [])
            if has_tcp_normal_non_ru and any(str((ob_by_tag.get(str(fm)) or {}).get("type") or "") in ("hysteria2", "tuic") for fm in fast_members):
                audit_issues.append(t("UDP-узел (Hysteria2/TUIC) попал в VPN Быстрый Авто", "UDP node (hysteria2/tuic) leaked into VPN Быстрый Авто"))
            has_normal_non_ru = any(
                isinstance(o, dict)
                and str(o.get("type") or "") in ("vless", "vmess", "trojan", "hysteria2", "tuic", "shadowsocks", "anytls", "socks", "http")
                and str(o.get("tag") or "") not in ("VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)", "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)", "VPN Ручной → VPS")
                and not str(o.get("tag") or "").startswith(("VPS ", "VPN Авто → VPS", "VPN Ручной → VPS", "VPN → VPS"))
                and not wl_re.search(str(o.get("tag") or ""))
                and not ru_excl_re.search(str(o.get("tag") or ""))
                for o in (data.get("outbounds") or [])
            )
            wl_ws_outs = [
                o for o in (data.get("outbounds") or [])
                if isinstance(o, dict)
                and o.get("type") in ("vless", "trojan")
                and (o.get("transport") or {}).get("type") == "ws"
                and wl_re.search(str(o.get("tag") or ""))
            ]
            for wo in wl_ws_outs:
                wtag = str(wo.get("tag") or "")
                whdrs = (wo.get("transport") or {}).get("headers") or {}
                whost = next(
                    (str(v or "").strip() for k, v in whdrs.items() if str(k).strip().lower() == "host" and str(v or "").strip()),
                    "",
                )
                walpn = (wo.get("tls") or {}).get("alpn")
                if not whost or walpn != ["http/1.1"]:
                    audit_issues.append(t(f"узел {wtag} без WS headers.Host или alpn http/1.1", f"whitelist node {wtag} missing WS headers.Host or alpn http/1.1"))
                if has_normal_non_ru and wtag in fast_members:
                    audit_issues.append(t(f"whitelist-узел {wtag} попал в VPN Быстрый Авто", f"whitelist node {wtag} leaked into VPN Быстрый Авто"))
        if (data.get("route") or {}).get("find_process") is not True:
            audit_issues.append(t("Android sing-box.json без route.find_process: true", "Android sing-box.json missing route.find_process: true"))
        has_tun_v6 = False
        has_tun_udp_map = False
        has_mob_mtu = False
        has_mob_gvisor = False
        has_255_excl = False
        has_loopback_excl = False
        for ib in (data.get("inbounds") or []):
            if isinstance(ib, dict) and ib.get("type") == "tun":
                addrs = ib.get("address") or []
                if any(":" in str(a) for a in addrs):
                    has_tun_v6 = True
                if ib.get("udp_mapping") == "endpoint_independent":
                    has_tun_udp_map = True
                if ib.get("mtu") == 1400:
                    has_mob_mtu = True
                if ib.get("stack") == "gvisor":
                    has_mob_gvisor = True
                for c in (ib.get("route_exclude_address") or []):
                    cs = str(c).strip()
                    if cs == "255.255.255.255/32":
                        has_255_excl = True
                    if cs in ("::1/128", "127.0.0.0/8"):
                        has_loopback_excl = True
                    try:
                        if ipaddress.ip_address("172.19.0.2") in ipaddress.ip_network(str(c), strict=False):
                            audit_issues.append(t("172.19.0.2 исключён из TUN", "172.19.0.2 excluded from TUN"))
                            break
                    except Exception:
                        pass
        if not has_tun_v6:
            audit_issues.append(t("TUN без перехвата IPv6", "TUN missing IPv6 intercept"))
        if not has_tun_udp_map:
            audit_issues.append(t("TUN без Full-Cone udp_mapping", "TUN missing endpoint_independent udp_mapping"))
        if not has_mob_mtu:
            audit_issues.append(t("мобильный TUN без mtu 1400", "mobile TUN missing mtu 1400"))
        if not has_mob_gvisor:
            audit_issues.append(t("мобильный TUN без stack: gvisor", "mobile TUN missing stack: gvisor"))
        if has_255_excl:
            audit_issues.append(t("лишний 255.255.255.255/32 в мобильном TUN", "unexpected 255.255.255.255/32 in mobile TUN"))
        if has_loopback_excl:
            audit_issues.append(t("loopback (::1/128 или 127.0.0.0/8) в route_exclude_address ломает Android TUN", "loopback (::1/128 or 127.0.0.0/8) in route_exclude_address breaks Android TUN"))
        with ThreadPoolExecutor(max_workers=4) as rpool:
            f_ios = rpool.submit(_curl_fetch_with_status, remote_url, "SFI/1.14.7", expected_ip, 6)
            srs_url = next(
                (str(r.get("url") or "") for r in ((data.get("route") or {}).get("rule_set") or []) if isinstance(r, dict) and "/rules/" in str(r.get("url") or "") and str(r.get("url") or "").endswith(".srs")),
                "",
            ) if self_sni_enabled else ""
            f_srs = None
            if srs_url:
                srs_host = urllib.parse.urlsplit(srs_url).hostname or ""
                srs_cmd = ["curl", "-4", "--http1.1", "-sS", "-o", "/dev/null", "-w", "%{http_code} %{size_download}", "--max-time", "4", "-A", "SFA/1.14.7"]
                if expected_ip and srs_host and not re.match(r"^\d+\.\d+\.\d+\.\d+$", srs_host):
                    srs_cmd.extend(["--resolve", f"{srs_host}:443:{expected_ip}"])
                srs_cmd.append(srs_url)
                f_srs = rpool.submit(run, srs_cmd, 6)
            f_mh = (
                rpool.submit(_curl_fetch_with_status, remote_mihomo_url, "ClashMi/1.0.0 platform/android ClashMeta/1.19.20; mihomo/1.19.20", expected_ip, 5)
                if remote_mihomo_url
                else None
            )
            f_mh_ios = (
                rpool.submit(_curl_fetch_with_status, remote_mihomo_url, "ClashMi/1.0.0 platform/ios ClashMeta/1.19.20; mihomo/1.19.20", expected_ip, 5)
                if remote_mihomo_url
                else None
            )
            if f_srs:
                srs_res = f_srs.result()
                srs_parts = (srs_res.stdout or "").strip().split()
                srs_code = int(srs_parts[0]) if (srs_parts and srs_parts[0].isdigit()) else 0
                srs_sz = int(srs_parts[1]) if (len(srs_parts) > 1 and srs_parts[1].isdigit()) else 0
                if srs_code != 200 or srs_sz < 16:
                    audit_issues.append(t("VPS /rules/*.srs не отдаются", "VPS /rules/*.srs unreachable"))
        ios_code, ios_body, _ = f_ios.result()
        ios_data = None
        if ios_code != 200:
            audit_issues.append(t("iOS SFI-профиль недоступен", "iOS SFI profile unreachable"))
        else:
            try:
                ios_data = json.loads(ios_body)
            except Exception:
                ios_data = None
                audit_issues.append(t("iOS SFI-профиль вернул невалидный JSON", "iOS SFI profile returned invalid JSON"))
        if isinstance(ios_data, dict):
            ios_tun = next((ib for ib in (ios_data.get("inbounds") or []) if isinstance(ib, dict) and ib.get("type") == "tun"), {})
            ios_excls = ios_tun.get("route_exclude_address") or []
            ios_route = ios_data.get("route") if isinstance(ios_data.get("route"), dict) else {}
            if ios_tun.get("stack") != "system" or ios_tun.get("mtu") != 1400 or "255.255.255.255/32" not in ios_excls:
                audit_issues.append(
                    t(
                        "Caddy не отдаёт sing-box-ios.json для SFI (нужен stack: system, mtu 1400 и 255.255.255.255/32)",
                        "Caddy not serving sing-box-ios.json to SFI (requires stack: system, mtu 1400, 255.255.255.255/32)",
                    )
                )
            if ios_route.get("auto_detect_interface") is not True or ios_route.get("default_network_strategy") is not None:
                audit_issues.append(
                    t(
                        "iOS SFI-профиль должен использовать чистый auto_detect_interface: true без default_network_strategy (иначе зависает LTE при переходе на Wi-Fi)",
                        "iOS SFI profile must use clean auto_detect_interface: true without default_network_strategy (avoids LTE sticking on Wi-Fi handoff)",
                    )
                )
            ios_comm_cnt = _count_comm_outbounds(ios_data)
            if ios_comm_cnt > 28:
                audit_issues.append(
                    t(
                        f"iOS SFI-профиль содержит {ios_comm_cnt} узлов (> лимита 28 для 50 МБ RAM)",
                        f"iOS SFI profile has {ios_comm_cnt} commercial nodes (> 28 cap for 50MB RAM)",
                    )
                )
            ios_cf = ((ios_data.get("experimental") or {}).get("cache_file") or {}) if isinstance(ios_data.get("experimental"), dict) else {}
            if not str(ios_cf.get("cache_id") or "").strip():
                audit_issues.append(t("iOS SFI-профиль без experimental.cache_file.cache_id", "iOS SFI profile missing experimental.cache_file.cache_id"))
            for uo in (ios_data.get("outbounds") or []):
                if isinstance(uo, dict) and uo.get("type") == "urltest" and uo.get("interrupt_exist_connections") is not False:
                    audit_issues.append(t(f"у iOS-группы {uo.get('tag')} не задан interrupt_exist_connections: false", f"iOS urltest group {uo.get('tag')} missing interrupt_exist_connections: false"))
                    break
            ios_rules = ios_route.get("rules") or []
            if not (routing_mode == "vpn_only" and ios_comm_cnt < 1):
                ios_tor_ok = (
                    any(isinstance(r, dict) and r.get("protocol") == ["bittorrent"] and r.get("outbound") in ("Торренты", "🧲 Торренты") for r in ios_rules)
                    and any(isinstance(r, dict) and "router.bittorrent.com" in (r.get("domain_suffix") or []) and r.get("outbound") in ("Торренты", "🧲 Торренты") for r in ios_rules)
                    and any(isinstance(r, dict) and r.get("port_range") == ["6881:6999"] and r.get("outbound") in ("Торренты", "🧲 Торренты") for r in ios_rules)
                )
                ios_has_pkg_proc = any(
                    isinstance(r, dict) and any(k in r for k in ("package_name", "package_name_regex", "process_name", "process_path_regex"))
                    for r in ios_rules
                )
                if not ios_tor_ok or ios_has_pkg_proc:
                    audit_issues.append(
                        t(
                            "iOS SFI-профиль должен содержать правила protocol/трекеры/порты 6881:6999 без package_name/process_name",
                            "iOS SFI profile must include bittorrent protocol/tracker/port 6881:6999 rules without package_name/process_name",
                        )
                    )
        mh_ok = False
        m_body = ""
        if remote_mihomo_url and f_mh is not None:
            m_code, m_body, _ = f_mh.result()
            mh_ok = (m_code == 200 and len(m_body) > 128 and not m_body.lstrip().startswith("{") and ("mixed-port:" in m_body or "proxies:" in m_body))
            if mh_ok and self_sni_enabled and "raw.githubusercontent.com" in m_body:
                audit_issues.append(t("mihomo-базы ведут на GitHub", "mihomo rules still use GitHub URLs"))
            if mh_ok:
                mh_head = m_body.split("rules:", 1)[0]
                if "inet6-address:" not in mh_head:
                    audit_issues.append(t("mihomo без inet6-address", "mihomo missing inet6-address"))
                if "stack: gvisor" not in mh_head or "mtu: 1400" not in mh_head:
                    audit_issues.append(t("mihomo без stack: gvisor / mtu: 1400", "mihomo missing stack: gvisor / mtu: 1400"))
                if "255.255.255.255/32" in mh_head:
                    audit_issues.append(t("лишний 255.255.255.255/32 в mihomo TUN", "unexpected 255.255.255.255/32 in mihomo TUN"))
                if "- ::1/128" in mh_head or re.search(r"route-exclude-address:\s*\n(?:\s+-\s+[^\n]+\n)*?\s+-\s+127\.0\.0\.0/8\b", mh_head):
                    audit_issues.append(t("loopback (::1/128 или 127.0.0.0/8) в mihomo TUN ломает Android", "loopback (::1/128 or 127.0.0.0/8) in mihomo TUN breaks Android"))
                if "5223" not in m_body or "5228" not in m_body:
                    audit_issues.append(t("mihomo без Push-портов 5223/5228", "mihomo missing Push ports 5223/5228"))
                if "push.apple.com" not in mh_head or "ot.io.mi.com" not in mh_head.lower():
                    audit_issues.append(t("mihomo без push.apple.com или ot.io.mi.com в fake-ip-filter", "mihomo missing push.apple.com or ot.io.mi.com fake-ip-filter"))
                mh_host = (urllib.parse.urlsplit(str(remote_mihomo_url or "")).hostname or "").strip().lower().rstrip(".")
                if mh_host and not re.match(r"^\d+\.\d+\.\d+\.\d+$", mh_host) and ":" not in mh_host and f'"{mh_host}"' not in mh_head.lower():
                    audit_issues.append(t("домен VPS отсутствует в mihomo fake-ip-filter", "VPS host missing from mihomo fake-ip-filter"))
                if "direct-nameserver-follow-policy: true" not in mh_head:
                    audit_issues.append(t("mihomo без direct-nameserver-follow-policy: true", "mihomo missing direct-nameserver-follow-policy: true"))
                dns_blk_m = re.search(r"(?ms)^\s*direct-nameserver:\s*\n(.*?)(?=^\s{2}[a-z-]+:|^\S|\Z)", mh_head)
                dns_blk_txt = dns_blk_m.group(1) if dns_blk_m else ""
                if ("freedns.controld.com" not in dns_blk_txt) and ("sky.rethinkdns.com" not in dns_blk_txt):
                    audit_issues.append(t("mihomo direct-nameserver без DoH-фоллбека", "mihomo direct-nameserver missing DoH fallback"))
                if ("🇷🇺 РФ" in mh_head or "RULE-SET,ru-blocked," in m_body):
                    if "DOMAIN-SUFFIX,dzen.ru," not in m_body or "dzen.ru" not in mh_head.lower():
                        audit_issues.append(t("mihomo без Dzen в правилах/fake-ip-filter", "mihomo missing Dzen rules or fake-ip-filter"))
                if "DOMAIN-SUFFIX,ad.mail.ru,REJECT" in m_body or "DOMAIN-SUFFIX,alt-ad.mail.ru,REJECT" in m_body:
                    audit_issues.append(t("mihomo содержит устаревший REJECT рекламы VK (ad.mail.ru)", "mihomo contains obsolete VK ad REJECT rule (ad.mail.ru)"))
                if ("Россия" in mh_head or "🇷🇺 РФ" in mh_head or "RULE-SET,ru-blocked," in m_body):
                    if "DOMAIN-SUFFIX,vk-apps.com," not in m_body or "DOMAIN-SUFFIX,my.com," not in m_body:
                        audit_issues.append(t("mihomo без единого контура VK (vk-apps.com / my.com)", "mihomo missing unified VK ecosystem rules (vk-apps.com / my.com)"))
                idx_push_m = m_body.lower().find("dst-port,5223")
                idx_quic_m = m_body.lower().find("and,((network,udp),(dst-port,443)),reject")
                if idx_quic_m >= 0 and (idx_push_m < 0 or idx_push_m >= idx_quic_m):
                    audit_issues.append(t("mihomo Push-правила ниже QUIC REJECT", "mihomo Push rules placed below QUIC REJECT"))
                static_cdn_checks = [
                    re.search(rf"(?im)^[ \t]*-\s*DOMAIN-SUFFIX,{re.escape(dom)},([^\n#]+)", m_body)
                    for dom in ("ytimg.com", "ggpht.com", "static-cdn.jtvnw.net", "pbs.twimg.com", "cdn.discordapp.com", "i.scdn.co", "mzstatic.com")
                ]
                if world_def != "DIRECT" and routing_mode in ("dual", "vpn_only"):
                    if idx_quic_m >= 0 and any(
                        (not m_ln) or m_ln.start() <= idx_quic_m or m_ln.group(1).strip() != "VPN Авто"
                        for m_ln in static_cdn_checks
                    ):
                        audit_issues.append(t("mihomo статика CDN должна идти через VPN Авто ниже QUIC REJECT", "mihomo static media CDNs must route via VPN Auto below QUIC REJECT"))
                elif world_def != "DIRECT" and routing_mode == "vps_only":
                    if idx_quic_m >= 0 and any((not m_ln) or m_ln.start() <= idx_quic_m for m_ln in static_cdn_checks):
                        audit_issues.append(t("mihomo статика CDN должна находиться ниже QUIC REJECT", "mihomo static media CDNs missing below QUIC REJECT"))
                if routing_mode in ("dual", "vps_only") and "VPS" in world_def:
                    idx_gem_m = m_body.lower().find("domain-suffix,robinfrontend-pa.googleapis.com,")
                    if idx_quic_m >= 0 and (idx_gem_m < 0 or idx_gem_m >= idx_quic_m):
                        audit_issues.append(t("mihomo Gemini Live HTTP/3 ниже QUIC REJECT", "mihomo Gemini Live HTTP/3 placed below QUIC REJECT"))
                    idx_gph_m = m_body.lower().find("domain-suffix,photos.google.com,")
                    idx_ig_m = m_body.lower().find("domain-suffix,cdninstagram.com,")
                    is_direct_vps = world_def.startswith("VPS") and "→ VPS" not in world_def
                    if is_direct_vps:
                        if idx_quic_m >= 0 and (idx_gph_m < 0 or idx_gph_m >= idx_quic_m or idx_ig_m < 0 or idx_ig_m >= idx_quic_m):
                            audit_issues.append(t("mihomo Google Фото / Instagram HTTP/3 ниже QUIC REJECT при прямом VPS", "mihomo Google Photos / Instagram HTTP/3 placed below QUIC REJECT on direct VPS"))
                    else:
                        if idx_quic_m >= 0 and (idx_gph_m < 0 or idx_gph_m <= idx_quic_m or idx_ig_m < 0 or idx_ig_m <= idx_quic_m):
                            audit_issues.append(t("mihomo Google Фото / Instagram должны быть ниже QUIC REJECT на 2-хоп цепочке", "mihomo Google Photos / Instagram must sit below QUIC REJECT on 2-hop chain"))
                mh_mi_m = re.search(r"DOMAIN-SUFFIX,io\.mi\.com,([^\n]+)", m_body)
                if not mh_mi_m or mh_mi_m.group(1).strip() in ("Весь мир", "🌍 Мир"):
                    audit_issues.append(t("mihomo Mi Home не настроен на 1-хоп", "mihomo Mi Home not routed via 1-hop"))
                has_mh_wa_scoped = (
                    "AND,((IP-CIDR,157.240.0.0/16,no-resolve),(NETWORK,UDP),(NOT,((DST-PORT,443))))" in m_body
                    or bool(re.search(
                        r"AND,\(\(OR,\([^\n]*\(IP-CIDR,157\.240\.0\.0/16,no-resolve\)[^\n]*\)\),\(NETWORK,UDP\),\(NOT,\(\(DST-PORT,443\)\)\)\)",
                        m_body,
                    ))
                )
                if not has_mh_wa_scoped or re.search(r"(?m)^\s*-\s*IP-CIDR,157\.240\.0\.0/16,", m_body):
                    audit_issues.append(t("mihomo WhatsApp 157.240.0.0/16 должен исключать UDP/443", "mihomo WhatsApp 157.240.0.0/16 must exclude UDP/443"))

                def _mh_group_blk(text: str, gname: str) -> str:
                    m_blk = re.search(
                        rf"(?ms)^[ \t]*-\s*name:\s*(?:'|\")?{re.escape(gname)}(?:'|\")?\s*\n(.*?)(?=^[ \t]*-\s*name:|^\S|\Z)",
                        text,
                    )
                    return m_blk.group(1) if m_blk else ""

                mh_uses_providers = "proxy-providers:" in mh_head
                mh_vpn_auto_blk = _mh_group_blk(mh_head, "VPN Авто")
                if mh_vpn_auto_blk and "interval: 25" not in mh_vpn_auto_blk:
                    audit_issues.append(t("mihomo VPN Авто должен использовать быстрый fallback interval: 25", "mihomo VPN Auto missing fast interval: 25 fallback"))
                mh_fast_blk = _mh_group_blk(mh_head, "VPN Быстрый Авто")
                if mh_fast_blk:
                    if not re.search(r"(?m)^\s*-\s*REJECT\s*$", mh_fast_blk):
                        audit_issues.append(t("mihomo VPN Быстрый Авто без fail-closed REJECT", "mihomo VPN Быстрый Авто missing fail-closed REJECT sentinel"))
                    if mh_uses_providers:
                        has_fast_tcp_members = bool(fast_auto_ob) and any(
                            str((ob_by_tag.get(str(fm)) or {}).get("type") or "") not in ("hysteria2", "tuic")
                            for fm in (fast_auto_ob.get("outbounds") or [])
                        )
                        if routing_mode in ("dual", "vpn_only") and has_fast_tcp_members and 'exclude-type: "hysteria2|tuic"' not in mh_fast_blk:
                            audit_issues.append(t("mihomo VPN Быстрый Авто без exclude-type: \"hysteria2|tuic\"", "mihomo VPN Быстрый Авто missing exclude-type: \"hysteria2|tuic\""))
                    else:
                        fast_items = re.findall(r'(?m)^\s*-\s*(.+?)\s*$', mh_fast_blk.split("url:", 1)[0])
                        if any(wl_re.search(it) for it in fast_items) and any(not wl_re.search(it) and it != "REJECT" for it in fast_items):
                            audit_issues.append(t("mihomo БС/Whitelist-узел попал в VPN Быстрый Авто", "mihomo Whitelist node leaked into VPN Быстрый Авто"))
                        if any("GAMING" in it.upper() for it in fast_items):
                            audit_issues.append(t("mihomo GAMING/UDP-узел попал в VPN Быстрый Авто", "mihomo GAMING/UDP node leaked into VPN Быстрый Авто"))
                        if any(
                            re.search(
                                r"(?i)Франкфурт|Амстердам|Берлин|Цюрих|Хельсинки|Париж|Лондон|Варшав|Герман|Нидерланд|Швейцар|Финлянд|Польш|Франц|Великобритан|\b(?:DE|NL|CH|FI|PL|FR|GB|UK)\b",
                                it,
                            )
                            for it in fast_items
                        ) and any(
                            re.search(r"(?i)Алмат|Стамбул|Дуба[йя]|Фуджейр|Бухарест|Софи[яи]|Almaty|Istanbul|Dubai|Fujairah|Bucharest|Sofia", it)
                            for it in fast_items
                        ):
                            audit_issues.append(t("mihomo не-EU узел (KZ/TR/AE/RO/BG) попал в VPN Быстрый Авто", "mihomo non-EU detour node (KZ/TR/AE/RO/BG) leaked into VPN Быстрый Авто"))
                mh_calls_blk = _mh_group_blk(mh_head, "Звонки Авто")
                if mh_calls_blk and "→ VPS" in mh_calls_blk:
                    audit_issues.append(t("mihomo в Звонки Авто попал 2-хоповый чейн", "mihomo 2-hop chain leaked into Звонки Авто"))
                if mh_calls_blk and "max-failed-times: 2" not in mh_calls_blk:
                    audit_issues.append(t("mihomo Звонки Авто должен использовать max-failed-times: 2", "mihomo Звонки Авто must use max-failed-times: 2"))
                if "type: vless" in mh_head and "packet-encoding: xudp" not in mh_head:
                    audit_issues.append(t("mihomo VLESS без packet-encoding: xudp (ломает UDP-звонки)", "mihomo VLESS missing packet-encoding: xudp (breaks UDP calls)"))
                if re.search(r"(?m)^\s*-\s*RULE-SET,(?:geoip-ru|ru_ip|geoip-by|by_ip|geoip-az|az_ip),", m_body):
                    audit_issues.append(t("mihomo geoip-* должен быть ограничен (NETWORK,tcp) против угона P2P UDP звонков", "mihomo geoip-* must be scoped to (NETWORK,tcp) to prevent P2P UDP hijack"))
                if not re.search(r"(?m)^\s*-\s*NETWORK,udp,", m_body):
                    audit_issues.append(t("mihomo без фоллбека NETWORK,udp в Звонки Авто перед MATCH", "mihomo missing NETWORK,udp fallback rule before MATCH"))
                mh_tor_blk = _mh_group_blk(mh_head, "Торренты") or _mh_group_blk(mh_head, "🧲 Торренты")
                if not mh_tor_blk or re.search(r'(?m)^\s*-\s*(?:["\']?)(?:VPS|VPN Авто|VPN Ручной|VPN Игры)(?:["\']?)\s*$', mh_tor_blk):
                    audit_issues.append(t("mihomo категория Торренты должна разрешать только VPN Торренты Авто/VPN Торренты/REJECT/DIRECT", "mihomo Torrents category must only allow VPN Torrents Auto/VPN Torrents/REJECT/DIRECT"))
                if (
                    "PROCESS-NAME,ru.yourok.torrserve," not in m_body
                    or "DOMAIN-SUFFIX,router.bittorrent.com," not in m_body
                    or "DST-PORT,6881-6999," not in m_body
                ):
                    audit_issues.append(
                        t(
                            "mihomo.yaml должен содержать правила анти-утечки торрентов (PROCESS-NAME/трекеры/порты 6881-6999)",
                            "mihomo.yaml missing torrent leak prevention rules (PROCESS-NAME/trackers/ports 6881-6999)",
                        )
                    )
                if has_non_torrent_comm:
                    for mh_grp_n in ("VPN Быстрый Авто", "VPN Ручной", "VPN Игры"):
                        mh_g_blk = _mh_group_blk(mh_head, mh_grp_n)
                        if mh_uses_providers:
                            if mh_g_blk and ("torrent|p2p" not in mh_g_blk or re.search(r"(?m)^\s*-\s*(?!exclude-).*?(?:torrent|\bp2p\b|торрент)", mh_g_blk, re.IGNORECASE)):
                                audit_issues.append(t(f"mihomo группа {mh_grp_n} не изолирована от Torrent/P2P-узлов", f"mihomo group {mh_grp_n} leaks Torrent/P2P nodes"))
                                break
                        elif mh_g_blk and re.search(r"(?m)^\s*-\s*.*?(?:torrent|\bp2p\b|торрент)", mh_g_blk, re.IGNORECASE):
                            audit_issues.append(t(f"mihomo группа {mh_grp_n} не изолирована от Torrent/P2P-узлов", f"mihomo group {mh_grp_n} leaks Torrent/P2P nodes"))
                            break

            if f_mh_ios is not None:
                m_ios_code, m_ios_body, _ = f_mh_ios.result()
            else:
                m_ios_code, m_ios_body = 0, ""
            mh_ios_ok = (
                m_ios_code == 200
                and len(m_ios_body) > 128
                and not m_ios_body.lstrip().startswith("{")
                and ("mixed-port:" in m_ios_body or "proxies:" in m_ios_body)
            )
            if not mh_ios_ok:
                audit_issues.append(t("iOS RabbitHole / Clash Mi профиль (mihomo-ios.yaml) недоступен", "iOS RabbitHole / Clash Mi profile (mihomo-ios.yaml) unreachable"))
            else:
                mh_ios_head = m_ios_body.split("rules:", 1)[0]
                if "stack: mips" not in mh_ios_head or "mtu: 1280" not in mh_ios_head or "255.255.255.255/32" not in mh_ios_head:
                    audit_issues.append(
                        t(
                            "Caddy не отдаёт mihomo-ios.yaml для iOS RabbitHole / Clash Mi (нужен stack: mips, mtu 1280 и 255.255.255.255/32)",
                            "Caddy not serving mihomo-ios.yaml to iOS RabbitHole / Clash Mi (requires stack: mips, mtu 1280, 255.255.255.255/32)",
                        )
                    )
                if "PROCESS-NAME,ru.yourok.torrserve," in m_ios_body or "- ::1/128" in mh_ios_head:
                    audit_issues.append(
                        t(
                            "mihomo-ios.yaml не должен содержать Android PROCESS-NAME или ::1/128",
                            "mihomo-ios.yaml must omit Android PROCESS-NAME and ::1/128",
                        )
                    )
        if routing_mode == "vpn_only":
            if expected_ip and (expected_ip in body or (ios_body and expected_ip in ios_body) or (mh_ok and expected_ip in m_body)):
                audit_issues.append(t("утечка IP VPS в профиле vpn_only", "VPS IP leaked in vpn_only profile"))
            if any(
                isinstance(o, dict) and (str(o.get("tag") or "").startswith("VPS") or "→ VPS" in str(o.get("tag") or ""))
                for o in (data.get("outbounds") or []) + ((ios_data or {}).get("outbounds") or [])
            ):
                audit_issues.append(t("VPS-теги попали в профиль vpn_only", "VPS outbound tags leaked into vpn_only profile"))
        return (200, outs, mh_ok, "; ".join(audit_issues))
    except Exception as e:
        return (0, humanize_net_error(lang, str(e), 0), False, "")


_DOH_WIRE_Q = "AAABAAABAAAAAAAAA3d3dwZnb29nbGUDY29tAAABAAE"


def _is_fakeip_addr(ip_str: str) -> bool:
    try:
        ip_obj = ipaddress.ip_address(str(ip_str or "").strip())
        return (ip_obj in ipaddress.ip_network("198.18.0.0/15")) or (ip_obj in ipaddress.ip_network("172.19.0.0/16"))
    except Exception:
        return False


def check_doh_wire_resolvers():
    endpoints = [
        ("Control D", f"https://freedns.controld.com/p0?dns={_DOH_WIRE_Q}"),
        ("RethinkDNS", f"https://sky.rethinkdns.com/dns-query?dns={_DOH_WIRE_Q}"),
    ]

    def _check_one(item):
        name, url = item
        for attempt in range(2):
            r = run([
                "curl", "-4", "-sS",
                "-H", "Accept: application/dns-message",
                "-o", "/dev/null",
                "-w", "%{http_code} %{size_download}",
                "--max-time", "4",
                url,
            ], 6)
            parts = (r.stdout or "").strip().split()
            code = parts[0] if parts else ""
            sz = int(parts[1]) if (len(parts) > 1 and parts[1].isdigit()) else 0
            if code == "200" and sz >= 12:
                return f"{name} (HTTP {code})"
            if attempt == 0:
                time.sleep(0.25)
        return None

    with ThreadPoolExecutor(max_workers=2) as pool:
        return [res for res in pool.map(_check_one, endpoints) if res]


def _probe_udp_stun(host: str, port: int, timeout: float = 2.2, attempts: int = 2):
    resolved = ""
    fake_dns = False
    unique_ips = []
    try:
        infos = socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_DGRAM)
        if not infos:
            return False, False, ""
        seen_ips = set()
        for info in infos:
            ip = str(info[4][0])
            if ip not in seen_ips:
                seen_ips.add(ip)
                unique_ips.append(ip)
        resolved = unique_ips[0]
        fake_dns = any(_is_fakeip_addr(ip) for ip in unique_ips)
    except Exception:
        return False, fake_dns, resolved

    targets = []
    seen_prefixes = set()
    for ip in unique_ips:
        prefix = ".".join(ip.split(".")[:3])
        if prefix not in seen_prefixes:
            seen_prefixes.add(prefix)
            targets.append(ip)
            if len(targets) >= 3:
                break
    if not targets:
        targets = unique_ips[:1]

    for attempt in range(max(1, attempts)):
        tx_map = {}
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                for ip in targets:
                    tx_id = os.urandom(12)
                    tx_map[tx_id] = ip
                    pkt = b"\x00\x01\x00\x00\x21\x12\xa4\x42" + tx_id
                    try:
                        s.sendto(pkt, (ip, port))
                    except Exception:
                        pass
                deadline = time.monotonic() + timeout
                while True:
                    rem = deadline - time.monotonic()
                    if rem <= 0:
                        break
                    s.settimeout(rem)
                    resp, _ = s.recvfrom(512)
                    if len(resp) >= 20 and resp[:2] == b"\x01\x01" and resp[8:20] in tx_map:
                        return True, fake_dns, tx_map[resp[8:20]]
        except Exception:
            pass
        if attempt + 1 < max(1, attempts):
            time.sleep(0.2)
    return False, fake_dns, resolved


def _probe_udp_no_ru_hijack(timeout: float = 2.2) -> bool:
    """Verify a literal Russian geoip-ru IP P2P UDP packet does not hijack a single VoIP NAT socket away from STUN."""
    ru_ip = "77.88.8.8"
    try:
        stun_infos = socket.getaddrinfo("stun.l.google.com", 19302, socket.AF_INET, socket.SOCK_DGRAM)
        if not stun_infos:
            return True
        stun_addr = stun_infos[0][4]
        if _is_fakeip_addr(str(stun_addr[0])):
            return False
        tx_id = os.urandom(12)
        stun_pkt = b"\x00\x01\x00\x00\x21\x12\xa4\x42" + tx_id
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.settimeout(timeout)
            # Simulate tgcalls P2P ICE probe to RU peer IP before hitting Telegram reflector / STUN
            s.sendto(b"\x00\x01\x00\x00\x21\x12\xa4\x42" + os.urandom(12), (ru_ip, 54321))
            time.sleep(0.15)
            s.sendto(stun_pkt, stun_addr)
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                s.settimeout(max(0.1, deadline - time.monotonic()))
                resp, _ = s.recvfrom(512)
                if len(resp) >= 20 and resp[:2] == b"\x01\x01" and resp[8:20] == tx_id:
                    return True
    except Exception:
        return False
    return False


def check_voip_world_calls():
    def _chk_dom(dom):
        try:
            v_infos = socket.getaddrinfo(dom, 443, socket.AF_INET, socket.SOCK_STREAM)
            if v_infos and _is_fakeip_addr(str(v_infos[0][4][0])):
                return dom
        except Exception:
            pass
        return ""

    with ThreadPoolExecutor(max_workers=6) as pool:
        f_cf = pool.submit(_probe_udp_stun, "stun.cloudflare.com", 3478, 2.2)
        f_gg = pool.submit(_probe_udp_stun, "stun.l.google.com", 19302, 2.2)
        f_st2 = pool.submit(_probe_udp_stun, "stun1.l.google.com", 19302, 1.8)
        f_wa = pool.submit(lambda: tcp_ok("g.whatsapp.net", 5222, 2.5, 1) or tcp_ok("g.whatsapp.net", 443, 2.5, 1))
        f_tg = pool.submit(tcp_ok, "149.154.167.50", 443, 2.5, 1)
        f_doms = [pool.submit(_chk_dom, d) for d in ("ess.apple.com", "telegram.me", "g.whatsapp.net")]
        cf_ok, cf_fake, _ = f_cf.result()
        gg_ok, gg_fake, _ = f_gg.result()
        st2_ok, g1_fake, _ = f_st2.result()
        no_hijack_ok = _probe_udp_no_ru_hijack(2.2) if gg_ok else True
        wa_tcp_ok = f_wa.result()
        tg_tcp_ok = f_tg.result()
        fake_hits = []
        if cf_fake:
            fake_hits.append("stun.cloudflare.com")
        if gg_fake:
            fake_hits.append("stun.l.google.com")
        if g1_fake:
            fake_hits.append("stun1.l.google.com")
        fake_hits.extend(h for h in (f.result() for f in f_doms) if h)
    return {
        "cf_ok": cf_ok,
        "gg_ok": gg_ok,
        "st2_ok": st2_ok,
        "wa_tcp_ok": wa_tcp_ok,
        "tg_tcp_ok": tg_tcp_ok,
        "no_hijack_ok": no_hijack_ok,
        "fake_hits": fake_hits,
    }


def check_push_notifications():
    fake_hosts = []
    for host, port in (("1-courier.push.apple.com", 5223), ("mtalk.google.com", 5228)):
        try:
            infos = socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_STREAM)
            if infos and _is_fakeip_addr(str(infos[0][4][0])):
                fake_hosts.append(host)
        except Exception:
            pass
    with ThreadPoolExecutor(max_workers=2) as pool:
        f_apns = pool.submit(tcp_ok, "1-courier.push.apple.com", 5223, 2.8, 1)
        f_fcm = pool.submit(tcp_ok, "mtalk.google.com", 5228, 2.8, 1)
        apns_ok = f_apns.result()
        fcm_ok = f_fcm.result()
    return {
        "apns_ok": apns_ok,
        "fcm_ok": fcm_ok,
        "fake_hosts": fake_hosts,
    }


def check_voip_ru_calls():
    with ThreadPoolExecutor(max_workers=3) as pool:
        f_yn = pool.submit(_probe_udp_stun, "stun.rtc.yandex.net", 3478, 2.2)
        f_tm = pool.submit(run, ["curl", "-4", "-sS", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "4", "https://telemost.yandex.ru"], 6)
        f_jz = pool.submit(run, ["curl", "-4", "-sS", "-o", "/dev/null", "-w", "%{http_code}", "--max-time", "4", "https://salutejazz.ru"], 6)
        yn_ok, yn_fake, _ = f_yn.result()
        telemost_http = f_tm.result().stdout.strip()
        jazz_http = f_jz.result().stdout.strip()
    telemost_ok = telemost_http.isdigit() and (200 <= int(telemost_http) < 500)
    jazz_ok = jazz_http.isdigit() and (200 <= int(jazz_http) < 500)
    return {
        "stun_ok": yn_ok,
        "stun_fake": yn_fake,
        "telemost_ok": telemost_ok,
        "jazz_ok": jazz_ok,
    }


def check_vps_ssh_health(ssh_target, ssh_key, vps_ip, active_remote_token=""):
    raw_t = (ssh_target or "").strip()
    if raw_t:
        host_only = raw_t.split("@", 1)[-1]
        is_bare_alias = ("@" not in raw_t) and ("." not in host_only) and (":" not in host_only)
        target = f"root@{vps_ip}" if (is_bare_alias and vps_ip and not _has_defined_ssh_host_alias(raw_t)) else raw_t
    else:
        target = f"root@{vps_ip}" if vps_ip else ""
    safe_tok = re.sub(r"[^a-zA-Z0-9_-]", "", str(active_remote_token or "").strip())
    if target:
        import base64
        py_probe = """
import datetime as _dt, glob as _gl, json, os, re, shutil, subprocess, time as _tm, urllib.request
ACTIVE_TOKEN = __ACTIVE_TOKEN__
res = {"cpuCores": os.cpu_count() or 1}
if os.path.exists("/etc/os-release"):
    for ln in open("/etc/os-release", encoding="utf-8", errors="ignore"):
        if ln.startswith("PRETTY_NAME="):
            res["osPrettyName"] = ln.split("=", 1)[1].strip().strip('"')
            break
try:
    la = open("/proc/loadavg", encoding="utf-8").read().split()
    res["load1"], res["load5"] = float(la[0]), float(la[1])
except Exception:
    res["load1"], res["load5"] = 0.0, 0.0
try:
    mi = {ln.split(":")[0].strip(): int(ln.split(":")[1].strip().split()[0]) for ln in open("/proc/meminfo") if ":" in ln}
    mt = max(1, mi.get("MemTotal", 0))
    ma = mi.get("MemAvailable", mi.get("MemFree", 0))
    res["memUsedPct"] = max(0, min(100, int(round((mt - ma) * 100.0 / mt))))
except Exception:
    res["memUsedPct"] = 0
try:
    sv = os.statvfs("/")
    tot = sv.f_frsize * sv.f_blocks
    avail = sv.f_frsize * sv.f_bavail
    res["diskFreeGb"] = round(avail / (1024**3), 1)
    res["diskUsedPct"] = max(0, min(100, int(round((tot - avail) * 100.0 / max(1, tot)))))
except Exception:
    res["diskFreeGb"], res["diskUsedPct"] = 0.0, 0
res["rebootRequired"] = os.path.exists("/var/run/reboot-required")
def act(n):
    try:
        return subprocess.run(["systemctl", "is-active", n], text=True, capture_output=True, timeout=2).stdout.strip() == "active"
    except Exception:
        return False
res["svcXuiActive"] = act("x-ui")
res["svcCaddyActive"] = act("caddy")
res["svcHy2Active"] = act("hysteria-server")
res["svcSubgenActive"] = act("shytokryto-subgen.timer")
res["svcHy2CertTimer"] = act("sync-hy2-cert.timer")
try:
    res["tcpKeepaliveTime"] = int(open("/proc/sys/net/ipv4/tcp_keepalive_time", encoding="utf-8").read().strip())
except Exception:
    res["tcpKeepaliveTime"] = 0
try:
    sr = subprocess.run(["systemctl", "show", "-p", "Result", "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=2).stdout.strip()
    res["subgenFailed"] = bool(sr and sr not in ("success", ""))
except Exception:
    res["subgenFailed"] = False
try:
    ps_p = "/etc/shytokryto/provider_status.json"
    fresh_ts = 0
    if os.path.exists(ps_p):
        ps_j = json.loads(open(ps_p, encoding="utf-8").read())
        res["subgenUsingCache"] = bool(ps_j.get("usedCacheFallback"))
        res["subgenNodeCount"] = int(ps_j.get("nodeCount") or 0)
        fresh_ts = max(fresh_ts, int(ps_j.get("updatedAt") or 0))
    try:
        tz_env = dict(os.environ, TZ="UTC")
        ex_s = subprocess.run(
            ["systemctl", "show", "-p", "ExecMainExitTimestamp", "--value", "shytokryto-subgen.service"],
            text=True, capture_output=True, timeout=2, env=tz_env,
        ).stdout.strip()
        if ex_s:
            try:
                ex_dt = _dt.datetime.strptime(ex_s, "%a %Y-%m-%d %H:%M:%S %Z").replace(tzinfo=_dt.timezone.utc)
                fresh_ts = max(fresh_ts, int(ex_dt.timestamp()))
            except Exception:
                dr = subprocess.run(["date", "-d", ex_s, "+%s"], text=True, capture_output=True, timeout=2).stdout.strip()
                if dr.isdigit():
                    fresh_ts = max(fresh_ts, int(dr))
    except Exception:
        pass
    outs = _gl.glob("/var/www/shytokryto/sub-*/sing-box.json")
    if outs:
        fresh_ts = max(fresh_ts, int(max(os.path.getmtime(p) for p in outs)))
    cand_p = f"/var/www/shytokryto/sub-{ACTIVE_TOKEN}/sing-box.json" if ACTIVE_TOKEN else ""
    if cand_p and os.path.exists(cand_p):
        fresh_ts = max(fresh_ts, int(os.path.getmtime(cand_p)))
    if fresh_ts > 0:
        res["subgenStale"] = (int(_tm.time() - fresh_ts) > 10800)
except Exception:
    pass
if shutil.which("apt-get"):
    try:
        ao = subprocess.run(["apt-get", "-s", "-o", "Debug::NoLocking=true", "upgrade"], text=True, capture_output=True, timeout=5).stdout
        inst = [ln for ln in ao.splitlines() if ln.startswith("Inst ")]
        res["aptUpgradable"] = len(inst)
        res["aptSecurity"] = sum(1 for ln in inst if "security" in ln.lower())
    except Exception:
        res["aptUpgradable"], res["aptSecurity"] = 0, 0
try:
    xc_p = "/usr/local/x-ui/bin/config.json"
    if os.path.exists(xc_p):
        xj = json.loads(open(xc_p, encoding="utf-8", errors="ignore").read())
        vless_ibs = [ib for ib in (xj.get("inbounds") or []) if isinstance(ib, dict) and str(ib.get("protocol") or "").lower() == "vless"]
        res["xrayEmptyVlessPorts"] = [
            int(ib.get("port") or 0)
            for ib in vless_ibs
            if not ((ib.get("settings") or {}).get("clients") or [])
        ]
        res["sniffRouteOnly"] = all(bool((ib.get("sniffing") or {}).get("routeOnly")) for ib in vless_ibs) if vless_ibs else True
        freedom_ob = next((ob for ob in (xj.get("outbounds") or []) if isinstance(ob, dict) and str(ob.get("protocol") or "").lower() == "freedom"), None)
        res["freedomDomainStrategy"] = str(((freedom_ob or {}).get("settings") or {}).get("domainStrategy") or "")
except Exception:
    res["xrayEmptyVlessPorts"] = []
import hashlib as _hl
sha_map = {}
for _k, _sp in (("subgen", "/usr/local/bin/shytokryto-subgen.py"), ("rules_sync", "/usr/local/bin/shytokryto-rules-sync.py")):
    if os.path.exists(_sp):
        try:
            sha_map[_k] = _hl.sha256(open(_sp, "rb").read()).hexdigest()
        except Exception:
            pass
res["scriptSha256"] = sha_map
print(json.dumps(res))
""".replace("__ACTIVE_TOKEN__", repr(safe_tok))
        b64 = base64.b64encode(py_probe.encode("utf-8")).decode("ascii")
        cmd = [
            "ssh", "-o", "ConnectTimeout=4", "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            *_ssh_mux_opts(),
        ]
        _append_ssh_key_if_exists(cmd, ssh_key, ssh_target=target)
        cmd.extend(["--", target, f"echo '{b64}' | base64 -d | python3"])
        r = run(cmd, 8, env=_ssh_env())
        if r.returncode == 0 and "{" in (r.stdout or ""):
            try:
                raw = r.stdout[r.stdout.index("{"):]
                data = json.loads(raw)
                data["_live"] = True
                return data
            except Exception:
                pass

    hp = SUPPORT_DIR / "vps_health.json"
    if hp.exists():
        try:
            d = json.loads(hp.read_text(encoding="utf-8"))
            d["_live"] = False
            return d
        except Exception:
            pass
    return None


def detect_browsers():
    return [
        (str(b.get("name") or ""), str(b.get("id") or ""), str(b.get("engine") or ""))
        for b in _detect_installed_browsers()
        if b.get("name") and b.get("id") and b.get("engine")
    ]


def read_clash_api_proxies(ctrl="127.0.0.1:9090", secret=""):
    try:
        headers = {}
        if secret:
            headers["Authorization"] = f"Bearer {secret}"
        req = urllib.request.Request(f"http://{ctrl}/proxies", headers=headers)
        with urllib.request.urlopen(req, timeout=2.5) as resp:
            return json.loads(resp.read().decode("utf-8")).get("proxies") or {}
    except Exception:
        return None


def read_clash_api_proxy_delay(proxy_name, ctrl="127.0.0.1:9090", secret="", timeout_ms=2200):
    try:
        headers = {}
        if secret:
            headers["Authorization"] = f"Bearer {secret}"
        qs = urllib.parse.urlencode({"url": "http://captive.apple.com/hotspot-detect.html", "timeout": str(int(timeout_ms))})
        ep = urllib.parse.quote(str(proxy_name), safe="")
        req = urllib.request.Request(f"http://{ctrl}/proxies/{ep}/delay?{qs}", headers=headers)
        with urllib.request.urlopen(req, timeout=max(1.5, timeout_ms / 1000.0 + 0.8)) as resp:
            d = json.loads(resp.read().decode("utf-8")).get("delay")
            if isinstance(d, int) and d > 0:
                return d
    except Exception:
        return None
    return None


def check_clash_api_auth_enforced(ctrl="127.0.0.1:9090", secret=""):
    if not secret:
        return False
    try:
        req = urllib.request.Request(f"http://{ctrl}/proxies")
        with urllib.request.urlopen(req, timeout=1.5):
            return False  # Responded without token -> NOT protected!
    except urllib.error.HTTPError as he:
        return he.code in (401, 403)
    except Exception:
        return True  # Offline or refused


def check_vps_from_rf(ip, port, ms_unit):
    if not ip:
        return None
    try:
        req_n = urllib.request.Request("https://check-host.net/nodes/hosts", headers={"Accept": "application/json", "User-Agent": "shytokryto/0.1.4"})
        with urllib.request.urlopen(req_n, timeout=4.0) as r:
            nodes_map = json.loads(r.read().decode("utf-8")).get("nodes") or {}
        ru_nodes = []
        for nid, meta in nodes_map.items():
            loc = meta.get("location") or []
            if len(loc) >= 1 and str(loc[0]).lower() == "ru":
                city = str(loc[2]) if len(loc) >= 3 else nid.split(".")[0]
                ru_nodes.append((nid, city))
        if not ru_nodes:
            return None
        ru_nodes = ru_nodes[:4]
        qs = urllib.parse.urlencode([("host", f"{ip}:{port}")] + [("node", n) for n, _ in ru_nodes])
        req_c = urllib.request.Request(f"https://check-host.net/check-tcp?{qs}", headers={"Accept": "application/json", "User-Agent": "shytokryto/0.1.4"})
        with urllib.request.urlopen(req_c, timeout=4.0) as r:
            rid = json.loads(r.read().decode("utf-8")).get("request_id")
        if not rid:
            return None
        res_data = {}
        for _ in range(4):
            time.sleep(0.9)
            req_r = urllib.request.Request(f"https://check-host.net/check-result/{rid}", headers={"Accept": "application/json", "User-Agent": "shytokryto/0.1.4"})
            with urllib.request.urlopen(req_r, timeout=4.0) as r:
                res_data = json.loads(r.read().decode("utf-8")) or {}
            if all(res_data.get(n) is not None for n, _ in ru_nodes):
                break
        ok_cities, fail_cities = [], []
        for nid, city in ru_nodes:
            arr = res_data.get(nid)
            if isinstance(arr, list) and arr and isinstance(arr[0], dict) and ("time" in arr[0]) and not arr[0].get("error"):
                ok_cities.append(f"{city} {int(round(float(arr[0]['time']) * 1000))}{ms_unit}")
            elif arr is not None:
                fail_cities.append(city)
        total = len(ok_cities) + len(fail_cities)
        return (len(ok_cities), total, ok_cities, fail_cities) if total > 0 else None
    except Exception:
        return None


def check_sni_cert_dns_and_headers(domain, expected_ip):
    dns_ips = []
    for doh in (
        f"https://freedns.controld.com/p0?name={domain}&type=A",
        f"https://sky.rethinkdns.com/dns-query?name={domain}&type=A",
    ):
        try:
            req = urllib.request.Request(doh, headers={"Accept": "application/dns-json", "User-Agent": "shytokryto/0.1.4"})
            with urllib.request.urlopen(req, timeout=3.5) as r:
                ans = json.loads(r.read().decode("utf-8")).get("Answer") or []
                ips = [str(a.get("data")) for a in ans if a.get("type") == 1 and a.get("data")]
                if ips:
                    dns_ips = ips
                    break
        except Exception:
            pass
    tls_ver, days_left, cert_err = "", None, ""
    http_code, has_alt_svc, has_server_hdr = "", False, False
    for attempt in range(2):
        try:
            ctx = ssl.create_default_context()
            ctx.set_alpn_protocols(["http/1.1"])
            with socket.create_connection((expected_ip, 443), timeout=4.5) as raw_sock:
                with ctx.wrap_socket(raw_sock, server_hostname=domain) as ssock:
                    tls_ver = ssock.version() or ""
                    cert = ssock.getpeercert() or {}
                    na = cert.get("notAfter")
                    if na:
                        exp = datetime.datetime.strptime(na, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=datetime.timezone.utc)
                        days_left = (exp - datetime.datetime.now(datetime.timezone.utc)).days
                    ssock.settimeout(4.0)
                    req_bytes = f"HEAD / HTTP/1.1\r\nHost: {domain}\r\nUser-Agent: Mozilla/5.0\r\nConnection: close\r\n\r\n".encode("utf-8")
                    ssock.sendall(req_bytes)
                    chunks = []
                    total_b = 0
                    while total_b < 8192:
                        chunk = ssock.recv(4096)
                        if not chunk:
                            break
                        chunks.append(chunk)
                        total_b += len(chunk)
                        if b"\r\n\r\n" in b"".join(chunks):
                            break
                    raw_hdrs = b"".join(chunks).decode("utf-8", errors="replace")
                    for ln in raw_hdrs.splitlines():
                        low = ln.strip().lower()
                        if low.startswith("http/"):
                            parts = ln.split()
                            if len(parts) >= 2:
                                http_code = parts[1]
                        elif low.startswith("alt-svc:"):
                            has_alt_svc = True
                        elif low.startswith("server:") and "caddy" in low:
                            has_server_hdr = True
                    cert_err = ""
            if tls_ver and http_code:
                break
        except Exception as e:
            cert_err = str(e)
        if attempt == 0:
            time.sleep(0.35)

    if not http_code:
        cmd = ["curl", "-4", "-sSI", "--http1.1", "--max-time", "6"]
        if expected_ip:
            cmd.extend(["--resolve", f"{domain}:443:{expected_ip}"])
        cmd.append(f"https://{domain}/")
        for attempt in range(2):
            r_hdr = run(cmd, 8)
            for ln in (r_hdr.stdout or "").splitlines():
                low = ln.strip().lower()
                if low.startswith("http/"):
                    parts = ln.split()
                    if len(parts) >= 2:
                        http_code = parts[1]
                elif low.startswith("alt-svc:"):
                    has_alt_svc = True
                elif low.startswith("server:") and "caddy" in low:
                    has_server_hdr = True
            if http_code and http_code != "000":
                break
            if attempt == 0:
                time.sleep(0.35)
    return dns_ips, tls_ver, days_left, cert_err, http_code, has_alt_svc, has_server_hdr


def fetch_direct_isp_ip(active_ifaces=None):
    if _IS_SANDBOXED:
        return ""
    cands = list(active_ifaces or [])
    if not cands:
        if_list = run(["/sbin/ifconfig", "-l"], 2).stdout.split()
        cands = [x for x in if_list if re.match(r"^(?:en|bridge|pdp_ip)\d+$", x)]
    phys_if = ""
    for cand in cands:
        if f"interface: {cand}" in run(["/sbin/route", "-n", "get", "-ifscope", cand, "1.1.1.1"], 2).stdout:
            phys_if = cand
            break
    if not phys_if:
        return ""
    r = run(["curl", "-4", "-fsS", "--interface", phys_if, "--max-time", "3", "https://api4.ipify.org"], 4)
    ip = (r.stdout or "").strip()
    try:
        return ip if ip and ipaddress.ip_address(ip).version == 4 else ""
    except Exception:
        return ""


def _fetch_external_ipv4():
    for ep in ("https://api4.ipify.org", "https://ipv4.icanhazip.com", "https://checkip.amazonaws.com"):
        r_w = run(["curl", "-4", "-fsS", "--max-time", "5", ep], 6)
        cand = (r_w.stdout or "").strip()
        try:
            if cand and ipaddress.ip_address(cand).version == 4:
                return cand
        except Exception:
            pass
    return ""


_ROOT_DAEMON_FILES = (
    ("shytokryto-cored.sh", pathlib.Path("/usr/local/bin/shytokryto-cored.sh")),
    ("shytokryto-killswitch.sh", pathlib.Path("/usr/local/bin/shytokryto-killswitch.sh")),
    ("pf.shytokryto-killswitch.conf", pathlib.Path("/etc/pf.shytokryto-killswitch.conf")),
    ("local.shytokryto.core.plist", pathlib.Path("/Library/LaunchDaemons/local.shytokryto.core.plist")),
    ("local.shytokryto.killswitch.plist", pathlib.Path("/Library/LaunchDaemons/local.shytokryto.killswitch.plist")),
)


def _find_bundled_daemons_dir():
    cands = [
        pathlib.Path("/Applications/shytokryto.app/Contents/Resources/daemons"),
        _REAL_HOME / "Applications/shytokryto.app/Contents/Resources/daemons",
    ]
    repo = resolve_repo_dir(__file__)
    if repo:
        cands.append(repo / "macos/daemons")
    return next((c for c in cands if c.is_dir() and (c / "shytokryto-cored.sh").is_file()), None)


def _check_daemons_drift(bundled_dir=None, host_files=None):
    bdir = pathlib.Path(bundled_dir) if bundled_dir else _find_bundled_daemons_dir()
    if not bdir:
        return []
    targets = host_files if host_files is not None else _ROOT_DAEMON_FILES
    drifted = []
    for src_name, host_p in targets:
        bp = bdir / src_name
        hp = pathlib.Path(host_p)
        if not bp.is_file() or not hp.is_file():
            continue
        try:
            b_bytes = bp.read_bytes()
            if b"__HOME__" in b_bytes:
                b_bytes = b_bytes.replace(b"__HOME__", str(_REAL_HOME).encode("utf-8"))
            if hashlib.sha256(hp.read_bytes()).hexdigest() != hashlib.sha256(b_bytes).hexdigest():
                drifted.append(src_name)
        except Exception:
            continue
    return drifted


def _check_vps_scripts_drift(vh):
    if not isinstance(vh, dict) or not vh.get("_live"):
        return []
    remote_hashes = vh.get("scriptSha256")
    if not isinstance(remote_hashes, dict) or not remote_hashes:
        return []
    local_specs = (
        ("subgen", ("vps/shytokryto-subgen.py", "subgen.py")),
        ("rules_sync", ("cli/rules_sync.py", "rules_sync.py")),
    )
    drifted = []
    for key, (repo_rel, flat_name) in local_specs:
        rhash = str(remote_hashes.get(key) or "").strip().lower()
        if not rhash:
            continue
        lp = find_runtime_script(repo_rel, flat_name, anchor_file=__file__)
        if lp.is_file():
            try:
                lhash = hashlib.sha256(lp.read_bytes()).hexdigest().lower()
                if lhash != rhash:
                    drifted.append(lp.name)
            except Exception:
                pass
    return drifted


def main():
    p = argparse.ArgumentParser(add_help=False)
    p.add_argument("--lang", default=None)
    p.add_argument("--vps-ip", default=None)
    p.add_argument("--vps-sni", default=None)
    p.add_argument("--sub-host", default=None)
    p.add_argument("--json", action="store_true", dest="as_json")
    args, _ = p.parse_known_args()

    lang = detect_lang(args.lang)
    ctx = resolve_runtime_context(args.vps_ip, args.vps_sni, args.sub_host)
    vps_ip = ctx["ip"]
    vps_sni = ctx["sni"]
    routing_mode = ctx["routing_mode"]
    core_engine = ctx["core_engine"]
    has_vps_cfg = bool(vps_ip)
    foreign_sni = (not ctx["self_sni_enabled"]) or (is_foreign_or_missing_sni(vps_sni, vps_ip) if has_vps_cfg else False)
    desired_on = is_tunnel_desired_on()
    primary_proto = "Vision TCP" if (core_engine == "sing-box" or ctx["transport"] != "xhttp") else "XHTTP TCP"
    primary_port = ctx["vision_port"] if primary_proto.startswith("Vision") else ctx["xhttp_port"]

    def t(ru, en):
        return en if lang == "en" else ru

    ms_u = t("мс", "ms")
    ok_word = t("ок", "ok")

    group_titles = {
        "mac_system": t("Система и защита на Mac", "Mac System & Protection"),
        "vps_stealth": t("Сервер VPS и маскировка", "VPS Server & Stealth"),
        "subs_rules": t("Подписки VPN и базы правил", "VPN Subscriptions & Rule-Sets"),
        "leaks_dns": t("Защита от утечек и DNS", "Leak & DNS Protection"),
        "browsers": t("Браузеры и WebRTC", "Browsers & WebRTC"),
    }

    counts = {"ok": 0, "warn": 0, "err": 0, "info": 0}
    records = []
    fixes = []

    def row(item_id, group, kind, title, detail, fix=None, action=None, fix_actions=None):
        counts["info" if kind == "standby" else kind] += 1
        actions_list = []
        for fa in (fix_actions or []):
            if isinstance(fa, dict) and fa.get("id"):
                actions_list.append({"id": str(fa["id"]), "label": str(fa.get("label") or fa["id"])})
            elif isinstance(fa, (list, tuple)) and len(fa) >= 2:
                actions_list.append({"id": str(fa[0]), "label": str(fa[1])})
        if not actions_list and action:
            label_map = {
                "install_daemons": t("Переустановить службы", "Reinstall Daemons"),
                "fix_core": t("Починить и перезапустить ядро", "Repair & Restart Core"),
                "fix_permissions": t("Исправить права и защиту", "Harden Permissions"),
                "fix_guard_agent": t("Восстановить защиту и агент", "Restore Lock & Agent"),
                "fix_cli_mcp": t("Установить CLI и PATH", "Install CLI & PATH"),
                "rules_sync": t("Обновить базы правил", "Sync Rule-Sets"),
                "browsers": t("Настроить политики браузеров", "Apply Browser Policies"),
                "vps_sync": t("Синхронизировать профиль с VPS", "Sync Profile to VPS"),
                "vps_update": t("Обновить стек VPS", "Update VPS Stack"),
                "vps": t("Открыть VPS", "Open VPS"),
                "subs": t("Обновить подписки", "Refresh Subscriptions"),
                "ks_on": t("Включить Kill Switch", "Enable Kill Switch"),
                "ks_off": t("Выключить Kill Switch (DIRECT)", "Turn Off Kill Switch (DIRECT)"),
                "enable_tunnel": t("Включить туннель", "Enable Tunnel"),
            }
            actions_list = [{"id": action, "label": label_map.get(action, action)}]
        rec = {
            "id": item_id,
            "group": group,
            "group_title": group_titles.get(group, group),
            "status": kind,
            "title": title,
            "detail": detail,
            "hint": fix or "",
            "action": action or (actions_list[0]["id"] if actions_list else ""),
            "fixActions": actions_list,
        }
        records.append(rec)
        if fix:
            fixes.append((kind, title, fix))

    if _IS_SANDBOXED:
        ifc = ""
        utun = ""
        phys_ifaces = []
        has_phys_net = False
        port7890 = False
        px = None
    else:
        ifc = run(["/sbin/ifconfig"]).stdout
        utun = next(
            (m.group(1) for m in re.finditer(r"^(utun\d+):([\s\S]*?)(?=^\S|\Z)", ifc, re.M) if ("172.19.0." in m.group(2) or "198.18.0." in m.group(2))),
            "",
        )
        phys_ifaces = [
            m.group(1)
            for m in re.finditer(r"^((?:en|bridge|pdp_ip)\d+):([\s\S]*?)(?=^\S|\Z)", ifc, re.M)
            if re.search(r"\binet\s+(?!127\.|169\.254\.)\d+\.\d+\.\d+\.\d+", m.group(2))
            and ("status: inactive" not in m.group(2))
        ]
        has_phys_net = len(phys_ifaces) > 0
        port7890 = tcp_ok("127.0.0.1", 7890, 1.2)
        px = read_clash_api_proxies(secret=ctx["clash_api_secret"])

    cap_rem = 0
    ks_frozen = False
    if not _IS_SANDBOXED:
        if os.path.exists("/var/run/shytokryto-captive-until"):
            try:
                cap_rem = max(0, int(open("/var/run/shytokryto-captive-until").read().strip()) - int(time.time()))
            except Exception:
                cap_rem = 0
        ks_frozen = os.path.exists("/var/run/shytokryto-killswitch.frozen")
    has_net_probe = (not _IS_SANDBOXED) and has_phys_net and not (ks_frozen and not utun)

    with ThreadPoolExecutor(max_workers=14) as pool:
        fut_clock = pool.submit(check_clock_skew) if has_net_probe else None
        fut_rf_tcp = pool.submit(check_vps_from_rf, vps_ip, primary_port, ms_u) if (has_net_probe and has_vps_cfg and "RU" in ctx["enabled_dirs"]) else None
        fut_sni_cert = pool.submit(check_sni_cert_dns_and_headers, vps_sni, vps_ip) if (has_net_probe and has_vps_cfg and vps_sni and "." in vps_sni and not foreign_sni) else None
        fut_remote = pool.submit(check_remote_profile_health, ctx["remote_url"], ctx["remote_mihomo_url"], vps_ip, lang, ctx["self_sni_enabled"], routing_mode) if (has_net_probe and has_vps_cfg and ctx["remote_url"] and not foreign_sni) else None
        fut_vps_health = pool.submit(check_vps_ssh_health, ctx["ssh_target"], ctx["ssh_key"], vps_ip, ctx["remote_token"]) if (has_net_probe and has_vps_cfg) else None
        fut_isp_ip = pool.submit(fetch_direct_isp_ip, phys_ifaces) if (has_net_probe and utun) else None
        fut_doh = pool.submit(check_doh_wire_resolvers) if has_net_probe else None
        fut_voip_world = pool.submit(check_voip_world_calls) if (has_net_probe and utun) else None
        fut_voip_ru = pool.submit(check_voip_ru_calls) if (has_net_probe and utun and "RU" in ctx["enabled_dirs"]) else None
        fut_push = pool.submit(check_push_notifications) if (has_net_probe and utun) else None
        fut_ext_ip = pool.submit(_fetch_external_ipv4) if has_net_probe else None
        fut_ipv6 = pool.submit(run, ["curl", "-6", "-sS", "--max-time", "3", "https://api6.ipify.org"], 4) if (has_net_probe and utun) else None
        fut_lulu_ext = pool.submit(run, ["systemextensionsctl", "list"]) if not _IS_SANDBOXED else None
        fut_p443 = pool.submit(tcp_ok, vps_ip, ctx["vision_port"], 3.0) if (has_vps_cfg and has_net_probe) else None
        fut_p8443 = pool.submit(tcp_ok, vps_ip, ctx["xhttp_port"], 3.0) if (has_vps_cfg and has_net_probe) else None
        fut_p_fb = pool.submit(tcp_ok, vps_ip, ctx["fallback_vision_port"], 3.0) if (has_vps_cfg and has_net_probe and ctx["sni_fallback_enabled"]) else None
        fut_subs_reach = {
            sub["id"]: pool.submit(tcp_ok, sub["host"], sub.get("port", 443), 2.5)
            for sub in ctx["subs"]
            if has_net_probe and sub.get("host")
        }

        # =====================================================================
        # GROUP 1: MAC SYSTEM & PROTECTION
        # =====================================================================
        if _IS_SANDBOXED:
            row("core_daemon", "mac_system", "info", t("Системные службы (LaunchDaemon)", "System Daemons (LaunchDaemon)"),
                t("Пропущено в изолированной песочнице (живая ОС не проверялась)", "Skipped in isolated sandbox (host OS untouched)"))
            row("killswitch", "mac_system", "info", "Kill Switch (pf)",
                t("Пропущено в изолированной песочнице", "Skipped in isolated sandbox"))
        else:
            core_plist = "/Library/LaunchDaemons/local.shytokryto.core.plist"
            ks_plist = "/Library/LaunchDaemons/local.shytokryto.killswitch.plist"
            ks_sh = "/usr/local/bin/shytokryto-killswitch.sh"
            pf_conf = "/etc/pf.shytokryto-killswitch.conf"

            has_core_files = os.path.exists(core_plist) and os.path.exists("/usr/local/bin/shytokryto-cored.sh")
            has_core_daemon = False
            if has_core_files and os.path.exists("/var/db/shytokryto/ctl/wakeup.pipe"):
                try:
                    _fd = os.open("/var/db/shytokryto/ctl/wakeup.pipe", os.O_WRONLY | os.O_NONBLOCK)
                    os.close(_fd)
                    has_core_daemon = True
                except OSError:
                    has_core_daemon = False
            has_ks_daemon = os.path.exists(ks_plist) and os.path.exists(ks_sh) and (run(["pgrep", "-f", "shytokryto-killswitch.sh"]).returncode == 0)
            ks_subanchor_ok = has_ks_daemon and ("com.apple/shytokryto" in open(ks_sh, errors="ignore").read())
            pf_root_pass_ok = os.path.exists(pf_conf) and ("user root" in open(pf_conf, errors="ignore").read())
            drifted_daemons = _check_daemons_drift() if (has_core_daemon and has_ks_daemon) else []

            if has_core_daemon and has_ks_daemon and ks_subanchor_ok and pf_root_pass_ok and not drifted_daemons:
                row("core_daemon", "mac_system", "ok", t("Системные службы (LaunchDaemon)", "System Daemons (LaunchDaemon)"),
                    t(f"local.shytokryto.core ({core_engine}) + изолированный якорь pf com.apple/shytokryto",
                      f"local.shytokryto.core ({core_engine}) + isolated pf anchor com.apple/shytokryto"))
            elif not has_core_daemon:
                row("core_daemon", "mac_system", "warn", t("Системные службы (LaunchDaemon)", "System Daemons (LaunchDaemon)"),
                    t("Фоновая служба local.shytokryto.core не установлена", "Headless daemon local.shytokryto.core not installed yet"),
                    t("Установи фоновые службы через кнопку справа.", "Install system daemons using the button below."),
                    action="install_daemons")
            elif drifted_daemons:
                drift_names = ", ".join(drifted_daemons[:3]) + (f" +{len(drifted_daemons) - 3}" if len(drifted_daemons) > 3 else "")
                row("core_daemon", "mac_system", "warn", t("Системные службы (LaunchDaemon)", "System Daemons (LaunchDaemon)"),
                    t(f"Фоновые службы устарели относительно версии приложения ({drift_names})",
                      f"Background daemons are outdated vs installed app ({drift_names})"),
                    t("Переустанови службы для обновления системных скриптов.", "Reinstall daemons to update system scripts."),
                    action="install_daemons")
            else:
                row("core_daemon", "mac_system", "warn", t("Системные службы (LaunchDaemon)", "System Daemons (LaunchDaemon)"),
                    t("Доступно обновление якоря pf (com.apple/shytokryto)", "pf sub-anchor update available (com.apple/shytokryto)"),
                    t("Переустанови службы для обновления системных скриптов.", "Reinstall daemons to update system scripts."),
                    action="install_daemons")

            ks_paused = os.path.exists("/var/db/shytokryto-killswitch.disabled")
            ks_armed = os.path.exists("/var/run/shytokryto-killswitch.armed")
            ks_proc_alive = has_ks_daemon and (run(["pgrep", "-f", "shytokryto-killswitch.sh"]).returncode == 0)

            if not has_ks_daemon:
                row("killswitch", "mac_system", "warn", "Kill Switch (pf)", t("Не установлен", "Not installed"),
                    t("Установи службы для защиты от утечек при падении туннеля.", "Install daemons for crash leak protection."), action="install_daemons")
            elif cap_rem > 0:
                row("killswitch", "mac_system", "standby", "Kill Switch (pf)",
                    t(f"Гостевой Wi‑Fi открыт ещё {cap_rem} с (защита вернётся сама)", f"Captive Wi‑Fi open for {cap_rem}s (auto-restores)"))
            elif ks_frozen:
                if desired_on:
                    row("killswitch", "mac_system", "err", "Kill Switch (pf)",
                        t("Сеть заморожена · обрыв туннеля", "Network frozen · tunnel dropped"),
                        t("Туннель оборвался — включи VPN или поставь Kill Switch на паузу для DIRECT.", "Tunnel dropped — enable VPN or pause Kill Switch for DIRECT."),
                        action="enable_tunnel",
                        fix_actions=[
                            ("enable_tunnel", t("Включить VPN", "Enable VPN")),
                            ("ks_off", t("Выключить Kill Switch (DIRECT)", "Turn Off Kill Switch (DIRECT)")),
                        ])
                else:
                    row("killswitch", "mac_system", "err", "Kill Switch (pf)",
                        t("Сеть закрыта (VPN выкл., Kill Switch вкл.)", "Network locked (VPN off, Kill Switch on)"),
                        t("Строгий режим блокирует внешний трафик при выключенном VPN. Включи VPN или отключи Kill Switch для DIRECT.", "Strict Lockdown blocks external traffic while VPN is off. Enable VPN or disable Kill Switch for DIRECT."),
                        action="enable_tunnel",
                        fix_actions=[
                            ("enable_tunnel", t("Включить VPN", "Enable VPN")),
                            ("ks_off", t("Выключить Kill Switch (DIRECT)", "Turn Off Kill Switch (DIRECT)")),
                        ])
            elif ks_paused:
                if not desired_on:
                    row("killswitch", "mac_system", "info", "Kill Switch (pf)", t("Выключен · чистый DIRECT", "Off · Pure DIRECT"))
                else:
                    row("killswitch", "mac_system", "warn", "Kill Switch (pf)", t("На паузе · при падении VPN сеть не заблокируется", "Paused · no crash block"),
                        t("Включи Kill Switch обратно.", "Re-enable Kill Switch."), action="ks_on")
            elif ks_armed and ks_proc_alive:
                row("killswitch", "mac_system", "ok", "Kill Switch (pf)", t("На охране · событийный (~50 мс, 0 фоновых fork)", "Armed · event-driven (~50 ms, 0 idle forks)"))
            else:
                row("killswitch", "mac_system", "standby", "Kill Switch (pf)", t("В режиме ожидания туннеля", "Standby (waiting for tunnel)"))

        tun_title = t(f"Туннель ядра ({core_engine})", f"Core Tunnel ({core_engine})")
        if utun:
            status_path = (CORE_CTL_DIR.parent / "status.json") if _IS_SANDBOXED else pathlib.Path("/var/db/shytokryto/status.json")
            status_last_err = ""
            if status_path.exists():
                try:
                    status_last_err = str((json.loads(status_path.read_text(encoding="utf-8"))).get("lastError") or "").strip()
                except Exception:
                    status_last_err = ""
            p_state = t("открыт" if port7890 else "закрыт", "open" if port7890 else "closed")
            if px is None:
                row("core_tunnel", "mac_system", "warn", tun_title,
                    t(f"Интерфейс {utun} поднят, но Clash API 9090 не отвечает · прокси 7890 {p_state}",
                      f"{utun} is up, but Clash API 9090 is unreachable · proxy 7890 {p_state}"),
                    t("Перезапусти и почини ядро.", "Restart and repair core engine."), action="fix_core")
            elif status_last_err:
                row("core_tunnel", "mac_system", "warn", tun_title,
                    t(f"Активен ({utun}) · ошибка ядра: {status_last_err[:80]}",
                      f"Active ({utun}) · core error: {status_last_err[:80]}"),
                    t("Перезапусти и почини ядро.", "Restart and repair core engine."), action="fix_core")
            else:
                row("core_tunnel", "mac_system", "ok", tun_title, t(f"Активен ({utun}) · прокси 7890 {p_state} · 0 окон GUI", f"Active ({utun}) · proxy 7890 {p_state} · 0 GUI windows"))
        elif cap_rem > 0:
            row("core_tunnel", "mac_system", "standby", tun_title, t(f"На паузе гостевого Wi‑Fi (ещё {cap_rem} с)", f"Paused for Captive Wi‑Fi ({cap_rem}s left)"))
        elif not desired_on:
            row("core_tunnel", "mac_system", "standby", tun_title, t("Выключен пользователем (ожидание запуска)", "Turned off by user (standby)"))
        else:
            row("core_tunnel", "mac_system", "err", tun_title, t("Туннель включён, но интерфейс utun не поднят", "Tunnel enabled, but no utun interface is up"),
                t("Перезапусти и почини ядро.", "Restart and repair core engine."), action="fix_core")

        third_party = _detect_third_party_vpn()
        if third_party.get("detected"):
            tp_items = ", ".join(str(x) for x in (third_party.get("items") or [])[:4])
            if utun or desired_on:
                row(
                    "third_party_vpn",
                    "mac_system",
                    "warn",
                    t("Сторонний VPN / системный прокси", "Third-Party VPN / System Proxy"),
                    tp_items,
                    t(
                        "Выключи другой VPN и убери его из автозапуска (удалять сразу не обязательно), чтобы избежать конфликтов utun/DNS/Kill Switch.",
                        "Turn off the other VPN and disable its autostart (no need to uninstall immediately) to avoid utun/DNS/Kill Switch conflicts.",
                    ),
                )
            else:
                row(
                    "third_party_vpn",
                    "mac_system",
                    "info",
                    t("Активен сторонний VPN (настройка поверх)", "Third-Party VPN Active (Onboarding)"),
                    tp_items,
                    t(
                        "Держи его включённым на время установки и проверки конфигов; выключи и сними с автозапуска перед первым запуском shytokryto.",
                        "Keep it enabled during install and config checks; disable it and its autostart right before turning shytokryto on.",
                    ),
                )

        # File permissions, AES-256-GCM vault & 127.0.0.1:9090 Bearer Auth audit
        perm_issues = []
        if SUPPORT_DIR.exists() and (stat.S_IMODE(SUPPORT_DIR.stat().st_mode) & 0o077) != 0:
            perm_issues.append("Support dir != 0700")
        if CONFIG_DIR.exists() and (stat.S_IMODE(CONFIG_DIR.stat().st_mode) & 0o077) != 0:
            perm_issues.append("Config dir != 0700")
        for fn in ("config_state.json", "secrets.vault", "secrets_runtime.json", "sing-box.json", "mihomo.yaml", "cache.db"):
            fp = SUPPORT_DIR / fn
            if fp.exists() and (stat.S_IMODE(fp.stat().st_mode) & 0o077) != 0:
                perm_issues.append(f"{fn} != 0600")
        if VAULT_KEY_PATH.exists() and (stat.S_IMODE(VAULT_KEY_PATH.stat().st_mode) & 0o077) != 0:
            perm_issues.append("vault.key != 0600")
        vault_path = SUPPORT_DIR / "secrets.vault"
        vault_ok = vault_path.exists() and vault_path.stat().st_size > 0 and (stat.S_IMODE(vault_path.stat().st_mode) & 0o077) == 0
        api_auth_ok = True if _IS_SANDBOXED else (bool(ctx["clash_api_secret"]) and check_clash_api_auth_enforced(secret=ctx["clash_api_secret"]))
        if not ctx["clash_api_secret"]:
            perm_issues.append(t("API 9090 без Bearer-токена", "API 9090 missing Bearer secret"))
        elif not api_auth_ok:
            perm_issues.append(t("API 9090 принял запрос без токена", "API 9090 accepted unauthenticated request"))
        if not perm_issues and vault_ok:
            row("file_security", "mac_system", "ok",
                t("Хранение ключей и защита API 9090", "Secret Vault & API 9090 Auth"),
                t("AES-256-GCM secrets.vault · права 0700/0600 · Clash API защищён 256-бит Bearer-токеном",
                  "AES-256-GCM secrets.vault · 0700/0600 perms · Clash API locked by 256-bit Bearer secret"))
        else:
            row("file_security", "mac_system", "warn",
                t("Хранение ключей и защита API 9090", "Secret Vault & API 9090 Auth"),
                ", ".join(perm_issues) if perm_issues else t("Нужно пересохранить ключи в secrets.vault", "Need to seal secrets into secrets.vault"),
                t("Усили права доступа и пересобери конфиг ядра с новым Bearer-токеном.", "Harden file permissions and rebuild core profile with Bearer secret."),
                action="fix_permissions")

        # LaunchAgent healthcheck + Homebrew lock + duplicate bundle
        if _IS_SANDBOXED:
            row("guard_agent", "mac_system", "info",
                t("Блокировка brew и фоновый агент", "Homebrew Lock & Health Agent"),
                t("Пропущено в изолированной песочнице (host ~/.zshrc и LaunchAgents не проверялись)", "Skipped in isolated sandbox (host ~/.zshrc and LaunchAgents untouched)"))
        else:
            health_plist = pathlib.Path.home() / "Library/LaunchAgents/local.shytokryto.healthcheck.plist"
            health_drifted = bool(health_plist.exists() and _check_daemons_drift(host_files=(("local.shytokryto.healthcheck.plist", health_plist),)))
            has_brew = bool(find_bin("brew"))
            zshrc_p = os.path.expanduser("~/.zshrc")
            zshrc_txt = open(zshrc_p, encoding="utf-8", errors="ignore").read() if os.path.exists(zshrc_p) else ""
            lock_ok = (not has_brew) or (
                ("HOMEBREW_FORBIDDEN_FORMULAE" in zshrc_txt and "sing-box" in zshrc_txt and "mihomo" in zshrc_txt)
                and ("HOMEBREW_FORBIDDEN_CASKS" in zshrc_txt and "lulu" in zshrc_txt)
            )
            dup_app = os.path.exists("/Applications/shytokryto.app") and os.path.exists(os.path.expanduser("~/Applications/shytokryto.app"))
            if lock_ok and health_plist.exists() and not health_drifted and not dup_app:
                ok_sub = (
                    t(
                        "brew pin + HOMEBREW_FORBIDDEN_* активны · LaunchAgent проверки раз в 30 мин",
                        "brew pin + HOMEBREW_FORBIDDEN_* active · LaunchAgent runs every 30m",
                    )
                    if has_brew
                    else t(
                        "Homebrew не установлен · LaunchAgent проверки раз в 30 мин активен",
                        "Homebrew not installed · 30m healthcheck LaunchAgent active",
                    )
                )
                row("guard_agent", "mac_system", "ok",
                    t("Блокировка brew и фоновый агент", "Homebrew Lock & Health Agent"),
                    ok_sub)
            else:
                notes = []
                if has_brew and not lock_ok:
                    notes.append(t("нет блокировки brew в ~/.zshrc", "missing brew lock in ~/.zshrc"))
                if not health_plist.exists():
                    notes.append(t("не установлен LaunchAgent проверки", "healthcheck LaunchAgent not installed"))
                elif health_drifted:
                    notes.append(t("LaunchAgent устарел относительно версии приложения", "healthcheck LaunchAgent outdated"))
                if dup_app:
                    notes.append(t("найдены дубли .app в /Applications и ~/Applications", "duplicate .app in /Applications & ~/Applications"))
                row("guard_agent", "mac_system", "warn",
                    t("Блокировка brew и фоновый агент", "Homebrew Lock & Health Agent"),
                    " · ".join(notes),
                    t("Восстанови блокировку Homebrew и LaunchAgent в 1 клик (или выполни shytokryto diag --fix fix_guard_agent).",
                      "Restore Homebrew lock and health LaunchAgent in 1 click (or run shytokryto diag --fix fix_guard_agent)."),
                    action="fix_guard_agent")

        # Core configs validation (active engine required; secondary engine validated when installed)
        sb_bin = find_bin("sing-box")
        mh_bin = find_bin("mihomo")
        sb_cfg = SUPPORT_DIR / "sing-box.json"
        mh_cfg = SUPPORT_DIR / "mihomo.yaml"
        prof_issues = []
        validated_engines = []
        if core_engine == "sing-box" or sb_bin:
            if not sb_bin:
                prof_issues.append("sing-box missing")
            elif not sb_cfg.exists():
                prof_issues.append("sing-box.json missing")
            elif run([sb_bin, "check", "-c", str(sb_cfg)], 5).returncode != 0:
                prof_issues.append("sing-box.json invalid")
            else:
                validated_engines.append("sing-box check ok")
        if core_engine == "mihomo" or mh_bin:
            if not mh_bin:
                prof_issues.append("mihomo missing")
            elif not mh_cfg.exists():
                prof_issues.append("mihomo.yaml missing")
            else:
                try:
                    mh_txt = mh_cfg.read_text(encoding="utf-8", errors="ignore")
                except Exception:
                    mh_txt = ""
                mh_work_dir = str(CORE_CTL_DIR.parent if "./ctl/rules/" in mh_txt else SUPPORT_DIR)
                if run([mh_bin, "-t", "-d", mh_work_dir, "-f", str(mh_cfg)], 5).returncode != 0:
                    prof_issues.append("mihomo.yaml invalid")
                else:
                    validated_engines.append("mihomo -t ok")

        if not prof_issues:
            lan_txt = t("LAN-обход вкл" if ctx["lan_bypass"] else "LAN-перехват вкл", "LAN bypass on" if ctx["lan_bypass"] else "LAN intercept on")
            eng_summary = " · ".join(validated_engines) if validated_engines else f"{core_engine} ok"
            row("core_configs", "mac_system", "ok", t("Валидация конфигов ядер", "Core Configs Validation"), f"{eng_summary} · {lan_txt}")
        else:
            row("core_configs", "mac_system", "warn", t("Валидация конфигов ядер", "Core Configs Validation"), ", ".join(prof_issues),
                t("Пересобери конфиги ядра.", "Rebuild core configs."), action="fix_core")

        # CLI launcher (~/.local/bin/shytokryto + ~/.zshrc PATH) & local MCP client connections
        cm_info = _inspect_cli_and_mcp()
        conn_clients = [str(c.get("name") or c.get("id")) for c in (cm_info.get("clients") or []) if isinstance(c, dict) and c.get("connected")]
        mcp_note = (
            f"MCP ({len(conn_clients)}: {', '.join(conn_clients)})"
            if conn_clients
            else t("MCP (0 клиентов подключено)", "MCP (0 clients connected)")
        )
        if cm_info.get("cliInstalled") and cm_info.get("pathConfigured"):
            row("cli_mcp", "mac_system", "ok",
                t("CLI, PATH и локальный MCP", "CLI, PATH & Local MCP"),
                f"~/.local/bin/shytokryto + PATH · {mcp_note}")
        else:
            miss_cm = []
            if not cm_info.get("cliInstalled"):
                miss_cm.append(t("нет ~/.local/bin/shytokryto", "missing ~/.local/bin/shytokryto"))
            if not cm_info.get("pathConfigured"):
                miss_cm.append(t("нет PATH в ~/.zshrc", "missing PATH in ~/.zshrc"))
            row("cli_mcp", "mac_system", "warn",
                t("CLI, PATH и локальный MCP", "CLI, PATH & Local MCP"),
                f"{' · '.join(miss_cm)} · {mcp_note}",
                t("Установи CLI в ~/.local/bin/shytokryto и добавь его в ~/.zshrc.", "Install ~/.local/bin/shytokryto and add it to ~/.zshrc."),
                action="fix_cli_mcp")

        # Clock skew + LuLu
        skew_s = fut_clock.result() if fut_clock else None
        clock_title = t("Точность часов macOS (Reality TLS)", "System Clock Accuracy (Reality TLS)")
        if not has_phys_net:
            row("clock_skew", "mac_system", "standby", clock_title, t("В ожидании Wi‑Fi / Ethernet", "Waiting for Wi‑Fi / Ethernet"))
        elif ks_frozen and not utun:
            row("clock_skew", "mac_system", "standby", clock_title, t("Проверка отложена (интернет закрыт Kill Switch)", "Deferred while Kill Switch locks external traffic"))
        elif skew_s is None:
            row("clock_skew", "mac_system", "info", clock_title, t("Серверы точного времени не ответили (проверь доступ в сеть)", "Time servers did not respond (check internet access)"))
        elif skew_s <= 45:
            row("clock_skew", "mac_system", "ok", clock_title, t(f"Расхождение {skew_s} с (норма для Reality ≤ 45 с)", f"Skew {skew_s}s (within ≤ 45s limit)"))
        else:
            row("clock_skew", "mac_system", "err", clock_title, t(f"Рассинхрон часов {skew_s} с — Reality может обрывать TLS!", f"Clock skew {skew_s}s — Reality handshakes will fail!"),
                t("Включи автосинхронизацию времени в Системных настройках macOS.", "Enable automatic time sync in macOS System Settings."))

        if _IS_SANDBOXED:
            row("lulu", "mac_system", "info", "LuLu Firewall",
                t("Пропущено в изолированной песочнице", "Skipped in isolated sandbox"))
        else:
            lulu_app = os.path.exists("/Applications/LuLu.app") or os.path.exists(os.path.expanduser("~/Applications/LuLu.app"))
            ext_out = fut_lulu_ext.result().stdout if fut_lulu_ext else ""
            lulu_ext = any("lulu" in l.lower() and ("activated" in l.lower() or "enabled" in l.lower()) for l in ext_out.splitlines())
            lulu_paused = False
            for lp in ("/Library/Objective-See/LuLu/preferences.plist", os.path.expanduser("~/Library/Preferences/com.objective-see.lulu.plist")):
                if os.path.exists(lp):
                    try:
                        if bool(plistlib.load(open(lp, "rb")).get("disabled")):
                            lulu_paused = True
                            break
                    except Exception:
                        pass
            if not lulu_app:
                row("lulu", "mac_system", "info", "LuLu Firewall", t("Не установлен (опциональный 2-й слой)", "Not installed (optional 2nd layer)"))
            elif not lulu_ext:
                row("lulu", "mac_system", "warn", "LuLu Firewall", t("Расширение Network Extension не активировано", "Network Extension not activated"),
                    t("Разреши LuLu в Системных настройках → Конфиденциальность и безопасность.", "Allow LuLu in System Settings → Privacy & Security."))
            elif lulu_paused:
                row("lulu", "mac_system", "err", "LuLu Firewall", t("На паузе в меню LuLu", "Paused in LuLu menu"),
                    t("Открой LuLu и нажми Enable.", "Open LuLu and click Enable."))
            else:
                row("lulu", "mac_system", "ok", "LuLu Firewall", t("Фильтрация активна", "Filtering active"))

        # =====================================================================
        # GROUP 2: VPS SERVER & STEALTH
        # =====================================================================
        if not has_vps_cfg:
            row("vps_configured", "vps_stealth", "info", t("Личный сервер VPS", "Personal VPS Server"),
                t("VPS не подключён (активный режим без VPS или начальная настройка)", "No VPS configured (subscription-only or initial setup)"))
        else:
            p443 = fut_p443.result() if fut_p443 else False
            p8443 = fut_p8443.result() if fut_p8443 else False
            p_fb = fut_p_fb.result() if fut_p_fb else True
            fb_port_tag = f" · {ctx['fallback_vision_port']}/tcp ({ok_word if p_fb else '✕'})" if ctx["sni_fallback_enabled"] else ""
            if not has_phys_net:
                row("vps_ports", "vps_stealth", "standby", t("Порты VPS (Vision / XHTTP)", "VPS Ports (Vision / XHTTP)"), t("Ожидание сети", "Waiting for network"))
            elif not has_net_probe:
                row("vps_ports", "vps_stealth", "standby", t("Порты VPS (Vision / XHTTP)", "VPS Ports (Vision / XHTTP)"), t("Сеть заблокирована Kill Switch", "Blocked by Kill Switch"))
            elif p443 and p8443 and p_fb:
                row("vps_ports", "vps_stealth", "ok", t("Порты VPS (Vision / XHTTP)", "VPS Ports (Vision / XHTTP)"),
                    f"{ctx['vision_port']}/tcp ({ok_word}) · {ctx['xhttp_port']}/tcp ({ok_word}){fb_port_tag}")
            elif p443 or p8443:
                row("vps_ports", "vps_stealth", "warn", t("Порты VPS (Vision / XHTTP)", "VPS Ports (Vision / XHTTP)"),
                    f"{ctx['vision_port']}/tcp={'ok' if p443 else '✕'} · {ctx['xhttp_port']}/tcp={'ok' if p8443 else '✕'}{fb_port_tag}",
                    t("Проверь службы 3x-ui/Xray и UFW во вкладке VPS.", "Check 3x-ui/Xray & UFW in VPS tab."), action="vps")
            else:
                row("vps_ports", "vps_stealth", "err", t("Порты VPS (Vision / XHTTP)", "VPS Ports (Vision / XHTTP)"),
                    t("Оба порта VPS не отвечают с Mac", "Both VPS ports unreachable from Mac"),
                    t("Проверь питание сервера и статус x-ui во вкладке VPS.", "Check VPS status and x-ui service in VPS tab."), action="vps")

            if routing_mode in ("dual", "vps_only"):
                if not has_phys_net:
                    row("vps_backup_transports", "vps_stealth", "standby", t("Резервные транспорты VPS", "VPS Backup Transports"), t("Ожидание сети", "Waiting for network"))
                elif not has_net_probe:
                    row("vps_backup_transports", "vps_stealth", "standby", t("Резервные транспорты VPS", "VPS Backup Transports"), t("Сеть заблокирована Kill Switch", "Blocked by Kill Switch"))
                else:
                    vh_snap = fut_vps_health.result() if fut_vps_health else None
                    empty_vless = set(int(x) for x in ((vh_snap or {}).get("xrayEmptyVlessPorts") or []))
                    hy_hist = ((px.get("VPS (Hysteria2)") or {}).get("history") or []) if px else []
                    hy_last = hy_hist[-1].get("delay") if hy_hist else None
                    if ctx["self_sni_enabled"] and ctx["has_hy2"] and utun and px is not None and not (isinstance(hy_last, int) and hy_last > 0):
                        hy_last = read_clash_api_proxy_delay("VPS (Hysteria2)", secret=ctx["clash_api_secret"])
                    hy_live_ok = (not ctx["has_hy2"]) or (not (utun and px is not None)) or (isinstance(hy_last, int) and hy_last > 0)
                    hy_tag = (
                        t("откл. (чужой SNI)", "off (foreign SNI)")
                        if not ctx["self_sni_enabled"]
                        else (
                            t("не настроен", "not configured")
                            if not ctx["has_hy2"]
                            else (
                                f"{hy_last} {ms_u}"
                                if (isinstance(hy_last, int) and hy_last > 0)
                                else ("✕" if (utun and px is not None) else ok_word)
                            )
                        )
                    )
                    fb_port_s = ctx["fallback_vision_port"]
                    fb_hist = ((px.get("VPS (Fallback SNI)") or {}).get("history") or []) if px else []
                    fb_last = fb_hist[-1].get("delay") if fb_hist else None
                    if ctx["sni_fallback_enabled"] and p_fb and utun and px is not None and not (isinstance(fb_last, int) and fb_last > 0):
                        fb_last = read_clash_api_proxy_delay("VPS (Fallback SNI)", secret=ctx["clash_api_secret"])
                    fb_empty = ctx["sni_fallback_enabled"] and (int(fb_port_s) in empty_vless)
                    fb_live_ok = (not fb_empty) and p_fb and (not (utun and px is not None and ctx["sni_fallback_enabled"]) or (isinstance(fb_last, int) and fb_last > 0))
                    fb_tag = (
                        f"{fb_port_s}/tcp ({t('0 клиентов 3x-ui', '0 x-ui clients')})"
                        if fb_empty
                        else (
                            (f"{fb_port_s}/tcp ({fb_last} {ms_u})" if (isinstance(fb_last, int) and fb_last > 0) else f"{fb_port_s}/tcp ({ok_word if p_fb else '✕'})")
                            if ctx["sni_fallback_enabled"]
                            else t(f"SNI {fb_port_s}/tcp выкл.", f"SNI {fb_port_s}/tcp off")
                        )
                    )
                    xh_empty = int(ctx["xhttp_port"]) in empty_vless
                    xh_tag = f"XHTTP {ctx['xhttp_port']}/tcp ({t('0 клиентов 3x-ui', '0 x-ui clients') if xh_empty else (ok_word if p8443 else '✕')})"
                    all_bk_dead = (not p8443 or xh_empty) and (not (ctx["self_sni_enabled"] and ctx["has_hy2"] and hy_live_ok)) and (not (ctx["sni_fallback_enabled"] and fb_live_ok))
                    has_partial_broken = xh_empty or fb_empty or (ctx["self_sni_enabled"] and ctx["has_hy2"] and not hy_live_ok) or (ctx["sni_fallback_enabled"] and not fb_live_ok)
                    row(
                        "vps_backup_transports",
                        "vps_stealth",
                        "warn" if (all_bk_dead or has_partial_broken) else "ok",
                        t("Резервные транспорты VPS", "VPS Backup Transports"),
                        f"{xh_tag} · Hysteria2 {hy_tag} · {fb_tag}",
                        t("Проверь привязку клиентов 3x-ui (client_inbounds) и Резервный SNI во вкладке VPS.", "Check 3x-ui client_inbounds links and Fallback SNI in VPS tab.") if (all_bk_dead or has_partial_broken) else None,
                        action="vps" if (all_bk_dead or has_partial_broken) else "",
                    )

            if fut_rf_tcp:
                rf_tcp = fut_rf_tcp.result()
                if rf_tcp:
                    ok_n, tot_n, ok_c, fail_c = rf_tcp
                    det = ", ".join(ok_c) if ok_c else ", ".join(fail_c)
                    row("vps_rf_probe", "vps_stealth", "ok" if ok_n == tot_n else ("warn" if ok_n > 0 else "err"),
                        t("Доступность VPS из РФ (DPI-тест)", "VPS Reachability from RU (DPI probe)"),
                        f"TCP {ok_n}/{tot_n} ({det})",
                        None if ok_n > 0 else t("Смени IP сервера или проверь SNI.", "Server IP may be blocked from RU — check SNI."))

            if foreign_sni:
                if not ctx["self_sni_enabled"]:
                    row("vps_sni", "vps_stealth", "info", t("Маскировка Self-SNI и Caddy", "Self-SNI & Caddy Stealth"),
                        t(f"Режим чужого SNI ({vps_sni}) — Hysteria2 и HTTPS-ссылки для телефона отключены", f"Foreign SNI mode ({vps_sni}) — Hysteria2 & HTTPS QR disabled"))
                else:
                    row("vps_sni", "vps_stealth", "warn", t("Маскировка Self-SNI и Caddy", "Self-SNI & Caddy Stealth"),
                        t(f"Временный чужой SNI ({vps_sni}) — Hysteria2 и QR-ссылка отключены", f"Temporary foreign SNI ({vps_sni}) — Hysteria2 & HTTPS QR disabled"),
                        t("Привяжи свой домен в разделе «VPS».", "Bind your own domain in the VPS tab."), action="vps")
            elif fut_sni_cert:
                dns_ips, tls_ver, days_left, cert_err, sni_code, has_alt_svc, has_srv_hdr = fut_sni_cert.result()
                dns_ok = (vps_ip in dns_ips) if dns_ips else True
                hdr_clean = (not has_alt_svc) and (not has_srv_hdr)
                days_u = t("дн.", "d")
                ssl_tag = f"{tls_ver} · SSL {days_left} {days_u}" if (tls_ver and days_left is not None) else (tls_ver or "SSL error")
                if sni_code == "200" and dns_ok and hdr_clean and (days_left is None or days_left > 14):
                    row("vps_sni", "vps_stealth", "ok", t("Маскировка Self-SNI и Caddy", "Self-SNI & Caddy Stealth"), f"HTTP 200 · {ssl_tag} · Alt-Svc/Server скрыты")
                elif not dns_ok:
                    row("vps_sni", "vps_stealth", "err", t("Маскировка Self-SNI и Caddy", "Self-SNI & Caddy Stealth"),
                        f"DNS A = {','.join(dns_ips)} (!= {vps_ip})",
                        t("В DNS отключи проксирование (серое облако Cloudflare DNS Only).", "Set Cloudflare DNS to DNS Only (grey cloud)."), action="vps")
                else:
                    row("vps_sni", "vps_stealth", "warn", t("Маскировка Self-SNI и Caddy", "Self-SNI & Caddy Stealth"),
                        f"HTTP {sni_code or '000'} · {ssl_tag}" + (f" · {humanize_net_error(lang, cert_err)}" if cert_err else ""),
                        t("Проверь Caddy, 3x-ui и обнови стек в разделе «VPS».", "Check Caddy/3x-ui or update stack in VPS tab."), action="vps_update")

            if fut_vps_health:
                vh = fut_vps_health.result()
                if vh is None:
                    row("vps_ssh", "vps_stealth", "warn", t("Службы, ресурсы и апдейты VPS", "VPS Services, Load & Updates"),
                        t("Нет телеметрии SSH — проверь SSH-ключ во вкладке VPS", "SSH telemetry unavailable — verify SSH key in VPS tab"), action="vps")
                else:
                    cores = max(1, int(vh.get("cpuCores") or 1))
                    cpu_pct = int(round((float(vh.get("load1") or 0) / cores) * 100.0))
                    ram_pct = int(vh.get("memUsedPct") or 0)
                    dsk_pct = int(vh.get("diskUsedPct") or 0)
                    x_ok = bool(vh.get("svcXuiActive", True))
                    c_ok = bool(vh.get("svcCaddyActive", True)) if not foreign_sni else True
                    h_ok = bool(vh.get("svcHy2Active", True)) if not foreign_sni else True
                    sbg_ok = bool(vh.get("svcSubgenActive", True))
                    svcs_txt = (
                        f"x-ui={'ok' if x_ok else 'STOP'}"
                        + (f", caddy={'ok' if c_ok else 'STOP'}, hy2={'ok' if h_ok else 'STOP'}" if not foreign_sni else "")
                        + ("" if sbg_ok else ", subgen=STOP")
                    )
                    det = f"CPU {cpu_pct}% · RAM {ram_pct}% · Disk {dsk_pct}% · {svcs_txt}"
                    reb = bool(vh.get("rebootRequired", False))
                    apt_sec = int(vh.get("aptSecurity") or 0)
                    subgen_fail = bool(vh.get("subgenFailed", False))
                    subgen_stale = bool(vh.get("subgenStale", False))
                    subgen_bad = (not sbg_ok) or subgen_fail or subgen_stale
                    stack_issues = []
                    if vh.get("xrayEmptyVlessPorts"):
                        stack_issues.append(t("пустые VLESS-порты", "empty VLESS ports"))
                    if "freedomDomainStrategy" in vh and vh.get("freedomDomainStrategy") != "ForceIPv4":
                        stack_issues.append("ForceIPv4")
                    if vh.get("sniffRouteOnly") is False:
                        stack_issues.append("sniffing.routeOnly")
                    if not foreign_sni and vh.get("svcHy2CertTimer") is False:
                        stack_issues.append("sync-hy2-cert.timer")
                    ka_t = int(vh.get("tcpKeepaliveTime") or 0)
                    if ka_t > 120:
                        stack_issues.append(f"keepalive={ka_t}s")
                    vps_drifted = _check_vps_scripts_drift(vh)
                    if not (x_ok and c_ok and h_ok) or dsk_pct >= 92 or ram_pct >= 95 or reb or apt_sec > 0 or subgen_bad or stack_issues or vps_drifted:
                        extra = []
                        if reb or apt_sec > 0:
                            extra.append(t("есть важные обновления / ребут", "updates/reboot pending"))
                        if subgen_bad:
                            extra.append(t("subgen устарел/ошибка", "subgen failed/stale"))
                        if vps_drifted:
                            extra.append(t(f"скрипты устарели ({', '.join(vps_drifted)})", f"scripts outdated ({', '.join(vps_drifted)})"))
                        if stack_issues:
                            extra.append(t("стек: ", "stack: ") + ", ".join(stack_issues))
                        only_sync = (x_ok and c_ok and h_ok) and dsk_pct < 92 and ram_pct < 95 and not reb and apt_sec == 0 and (subgen_bad or bool(vps_drifted)) and not stack_issues
                        row("vps_ssh", "vps_stealth", "err" if not (x_ok and c_ok and h_ok) else "warn",
                            t("Службы, ресурсы и апдейты VPS", "VPS Services, Load & Updates"),
                            det + (f" · {'; '.join(extra)}" if extra else ""),
                            t("Синхронизируй профили и скрипты с VPS в 1 клик.", "Sync profiles & scripts to VPS in 1 click.") if only_sync else t("Обнови стек и при необходимости перезагрузи VPS в 1 клик.", "Update VPS stack (with automatic kernel reboot if needed)."),
                            action="vps_sync" if only_sync else "vps_update")
                    else:
                        row("vps_ssh", "vps_stealth", "ok", t("Службы, ресурсы и апдейты VPS", "VPS Services, Load & Updates"), det)

            if fut_remote:
                r_res = fut_remote.result()
                r_code, r_val, mh_ok = r_res[0], r_res[1], r_res[2]
                audit_warn = r_res[3] if len(r_res) > 3 else ""
                if r_code == 200 and isinstance(r_val, int) and r_val > 0:
                    mh_tag = " + mihomo.yaml" if mh_ok else ""
                    if audit_warn:
                        row("vps_remote_profile", "vps_stealth", "warn", t("Подписка для телефона", "Mobile Remote Profile"),
                            t(f"Нужна синхронизация · {audit_warn}", f"Sync needed · {audit_warn}"),
                            t("Синхронизируй обновлённый профиль с VPS в 1 клик.", "Sync updated profile to VPS in 1 click."), action="vps_sync")
                    else:
                        row("vps_remote_profile", "vps_stealth", "ok", t("Подписка для телефона", "Mobile Remote Profile"),
                            f"HTTPS 200 · sing-box.json ({r_val} {t('серверов', 'outbounds')}){mh_tag}")
                else:
                    row("vps_remote_profile", "vps_stealth", "warn", t("Подписка для телефона", "Mobile Remote Profile"),
                        str(r_val),
                        t("Синхронизируй профиль с VPS в 1 клик (или обнови генератор на сервере).", "Sync profile to VPS in 1 click (or update VPS stack)."), action="vps_sync")

        # =====================================================================
        # GROUP 3: VPN SUBSCRIPTIONS & CLEAN RULE-SETS
        # =====================================================================
        if not ctx["subs"]:
            row("subs_list", "subs_rules", "info", t("Подписки VPN", "VPN Subscriptions"),
                t("Подписки VPN не добавлены (режим VPS или начальная настройка)", "No VPN subscriptions added"))
        else:
            prov_stat = {}
            ps_path = SUPPORT_DIR / "provider_status.json"
            if ps_path.exists():
                try:
                    prov_stat = json.loads(ps_path.read_text(encoding="utf-8"))
                except Exception:
                    prov_stat = {}
            def _fmt_skip_reasons(rmap: dict) -> str:
                if not isinstance(rmap, dict) or not rmap:
                    return ""
                labels = {
                    "excluded_stub": t("инфо-строки", "info stubs"),
                    "duplicate": t("дубли", "duplicates"),
                    "mieru": t("Mieru (только mihomo)", "Mieru (mihomo-only)"),
                    "xhttp": t("XHTTP (только mihomo)", "XHTTP (mihomo-only)"),
                    "amnezia_wg": t("AmneziaWG (только mihomo)", "AmneziaWG (mihomo-only)"),
                    "shadowtls_no_inner": t("ShadowTLS без SS", "standalone ShadowTLS"),
                    "unsupported_transport": t("неподдерж. транспорт", "unsupported transport"),
                    "invalid_fields": t("битые поля", "invalid fields"),
                }
                parts = []
                for rk, rv in rmap.items():
                    try:
                        iv = int(rv or 0)
                    except Exception:
                        continue
                    if iv <= 0:
                        continue
                    ks = str(rk)
                    if ks in labels:
                        lbl = labels[ks]
                    elif ks.startswith("unsupported_"):
                        lbl = ks[12:].upper()
                    else:
                        lbl = ks
                    parts.append(f"{lbl}: {iv}")
                return ", ".join(parts)

            subs_meta = prov_stat.get("subscriptions") if isinstance(prov_stat.get("subscriptions"), dict) else {}
            now_ep = int(time.time())
            for sub in ctx["subs"]:
                s_id = sub["id"]
                s_name = sub["name"]
                s_host = sub["host"]
                s_port = sub.get("port", 443)
                meta = subs_meta.get(s_id) if isinstance(subs_meta.get(s_id), dict) else {}
                reachable = fut_subs_reach[s_id].result() if s_id in fut_subs_reach else True
                cnt = int(meta["nodeCount"] if "nodeCount" in meta else (prov_stat.get("nodeCount") or 0))
                exp_at = int(meta["expireAt"] if "expireAt" in meta else (prov_stat.get("expireAt") or 0))
                used_cache = bool(meta.get("usedCacheFallback", prov_stat.get("usedCacheFallback", False)))
                skipped_n = int(meta["skippedNodes"] if "skippedNodes" in meta else (prov_stat.get("skippedNodes") or 0))
                skipped_r = meta.get("skippedReasons") if isinstance(meta.get("skippedReasons"), dict) else (
                    prov_stat.get("skippedReasons") if len(ctx["subs"]) == 1 and isinstance(prov_stat.get("skippedReasons"), dict) else {}
                )
                skip_rs_s = _fmt_skip_reasons(skipped_r)
                skip_suffix_ru = f" · пропущено {skipped_n}" + (f" ({skip_rs_s})" if skip_rs_s else "") if skipped_n > 0 else ""
                skip_suffix_en = f" · {skipped_n} skipped" + (f" ({skip_rs_s})" if skip_rs_s else "") if skipped_n > 0 else ""
                if exp_at > 0 and now_ep >= exp_at:
                    row(f"sub_{s_id}", "subs_rules", "err", f"{t('Подписка', 'Subscription')}: {s_name}",
                        t("Срок подписки истёк", "Subscription expired"),
                        t("Продли подписку или замени ссылку в «Подписки VPN».", "Renew subscription or update link in VPN Subscriptions."), action="subs")
                elif not has_phys_net:
                    row(f"sub_{s_id}", "subs_rules", "standby", f"{t('Подписка', 'Subscription')}: {s_name}",
                        t(f"Оффлайн · в кэше {cnt} серверов{skip_suffix_ru}", f"Offline · {cnt} cached nodes{skip_suffix_en}"))
                elif not has_net_probe:
                    row(f"sub_{s_id}", "subs_rules", "standby", f"{t('Подписка', 'Subscription')}: {s_name}",
                        t(f"Kill Switch · в кэше {cnt} серверов{skip_suffix_ru}", f"Kill Switch locked · {cnt} cached nodes{skip_suffix_en}"))
                elif cnt == 0 or not reachable:
                    row(f"sub_{s_id}", "subs_rules", "warn" if cnt > 0 else "err", f"{t('Подписка', 'Subscription')}: {s_name}",
                        t(f"Хост {s_host}:{s_port} недоступен · кэш: {cnt}{skip_suffix_ru}", f"Host {s_host}:{s_port} unreachable · cached: {cnt}{skip_suffix_en}"),
                        t("Обнови подписки — при блокировке провайдером загрузка пойдёт через туннель.", "Refresh subscriptions (retries through active tunnel)."), action="subs")
                elif used_cache:
                    row(f"sub_{s_id}", "subs_rules", "warn", f"{t('Подписка', 'Subscription')}: {s_name}",
                        t(f"Работает сохранённый кэш ({cnt} серверов){skip_suffix_ru}", f"Running on cached nodes ({cnt}){skip_suffix_en}"),
                        t("Попробуй обновить подписку через активный туннель.", "Refresh subscription via tunnel."), action="subs")
                else:
                    row(f"sub_{s_id}", "subs_rules", "ok", f"{t('Подписка', 'Subscription')}: {s_name}",
                        t(f"Активна · {cnt} серверов{skip_suffix_ru}", f"Healthy · {cnt} nodes{skip_suffix_en}"))

            eng_key = "singbox" if core_engine == "sing-box" else "mihomo"
            eng_skip_root = prov_stat.get("engineSkipped") if isinstance(prov_stat.get("engineSkipped"), dict) else {}
            eng_skip_map = eng_skip_root.get(eng_key) if isinstance(eng_skip_root.get(eng_key), dict) else {}
            eng_skip_total = sum(int(v or 0) for v in eng_skip_map.values()) if eng_skip_map else 0
            if eng_skip_total > 0:
                eng_rs_s = _fmt_skip_reasons(eng_skip_map)
                row("subs_engine_skipped", "subs_rules", "info",
                    t(f"Пропущено ядром {core_engine}", f"Skipped by {core_engine}"),
                    t(f"{eng_skip_total} узл." + (f" ({eng_rs_s})" if eng_rs_s else ""), f"{eng_skip_total} node(s)" + (f" ({eng_rs_s})" if eng_rs_s else "")))

        if routing_mode in ("dual", "vpn_only") and any(d in ctx["enabled_dirs"] for d in ("RU", "BY", "AZ")):
            pc_files = []
            for sub_ent in ctx["subs"]:
                sid = str(sub_ent.get("id") or "").strip()
                if sid and sid != "legacy":
                    safe_sid = re.sub(r"[^A-Za-z0-9._-]", "_", sid)
                    cand_p = SUPPORT_DIR / f"provider_cache_{safe_sid}.json"
                    if cand_p.exists():
                        pc_files.append(cand_p)
            if not pc_files:
                pc_p = SUPPORT_DIR / "provider_cache.json"
                if pc_p.exists():
                    pc_files = [pc_p]

            dir_patterns = {
                "RU": re.compile(r"(?i)Россия|Russia|Москва|Moscow|Санкт-Петербург|Saint[\s-]?Petersburg|\bSPB\b|Новосибирск|Екатеринбург|Казань|俄罗斯|🇷🇺|\bRU\b"),
                "BY": re.compile(r"(?i)Беларус|Белорус|Belarus|Минск|Minsk|Гомель|Брест|Гродно|Витебск|Могил[её]в|白俄罗斯|🇧🇾|\bBY\b"),
                "AZ": re.compile(r"(?i)Азербайджан|Azerbaijan|Баку|Baku|阿塞拜疆|🇦🇿|\bAZ\b"),
            }
            dir_excl_re = re.compile(
                r"(?i)Ukraine|Украин|Киев|Kyiv|Kiev|Україн|Київ|乌克兰|🇺🇦|\bUA\b|"
                r"Осталось\s*:|Истекает\s*:|Тариф\s*:|Подписка\s*:|Traffic\s*:|Expire\s*:|Remaining\s*:|t\.me/|https?://|网站|剩余|过期"
            )
            cached_dir_counts = {"RU": 0, "BY": 0, "AZ": 0}
            seen_by_dir = {"RU": set(), "BY": set(), "AZ": set()}
            try:
                for cpf in pc_files:
                    arr = json.loads(cpf.read_text(encoding="utf-8"))
                    if isinstance(arr, list):
                        for n in arr:
                            if not isinstance(n, dict):
                                continue
                            nm_n = str(n.get("name") or "")
                            if not nm_n or dir_excl_re.search(nm_n):
                                continue
                            sig = (str(n.get("server") or ""), str(n.get("port") or ""), nm_n)
                            for dcode, dre in dir_patterns.items():
                                if dre.search(nm_n) and sig not in seen_by_dir[dcode]:
                                    seen_by_dir[dcode].add(sig)
                                    cached_dir_counts[dcode] += 1
            except Exception:
                cached_dir_counts = {"RU": 0, "BY": 0, "AZ": 0}

            forbid_by_dir = ctx.get("forbid_by_dir") or {"RU": True, "BY": True, "AZ": True}
            if "RU" in ctx["enabled_dirs"]:
                ru_cnt = cached_dir_counts["RU"]
                if ru_cnt == 0:
                    row("dir_ru_redundancy", "subs_rules", "warn",
                        t("Узлы «🇷🇺 РФ» (резервирование)", "«🇷🇺 RU» Node Redundancy"),
                        t("0 российских узлов в кэше активных подписок", "0 Russian nodes in active subscriptions cache"),
                        t("Обнови подписки или разреши DIRECT для «🇷🇺 РФ» при поездке в РФ.", "Refresh subscriptions or allow DIRECT for «🇷🇺 RU» inside Russia."),
                        action="subs")
                elif ru_cnt == 1:
                    lock_note = t(
                        f"Только 1 узел РФ в подписке ({'Запретить DIRECT = ВКЛ' if forbid_by_dir.get('RU', True) else 'DIRECT разрешён'})",
                        f"Only 1 RU node in subscription ({'Forbid DIRECT = ON' if forbid_by_dir.get('RU', True) else 'DIRECT allowed'})"
                    )
                    row("dir_ru_redundancy", "subs_rules", "info",
                        t("Узлы «🇷🇺 РФ» (резервирование)", "«🇷🇺 RU» Node Redundancy"),
                        lock_note)
                else:
                    row("dir_ru_redundancy", "subs_rules", "ok",
                        t("Узлы «🇷🇺 РФ» (резервирование)", "«🇷🇺 RU» Node Redundancy"),
                        t(f"{ru_cnt} российских узлов в активных подписках", f"{ru_cnt} Russian nodes available"))

            if "BY" in ctx["enabled_dirs"] and cached_dir_counts["BY"] == 0 and forbid_by_dir.get("BY", True):
                row("dir_by_redundancy", "subs_rules", "warn",
                    t("Узлы «🇧🇾 РБ» (резервирование)", "«🇧🇾 BY» Node Redundancy"),
                    t("0 белорусских узлов при активном запрете DIRECT", "0 Belarusian nodes while Forbid DIRECT is ON"),
                    t("Добавь подписку с узлами РБ или разреши DIRECT для «🇧🇾 РБ» в параметрах профиля.", "Add a subscription with BY nodes or allow DIRECT for «🇧🇾 BY» in Profile Parameters."),
                    action="subs")

            if "AZ" in ctx["enabled_dirs"] and cached_dir_counts["AZ"] == 0 and forbid_by_dir.get("AZ", True) and not (routing_mode == "dual" and ctx["vps_cc"] == "AZ" and has_vps_cfg):
                row("dir_az_redundancy", "subs_rules", "warn",
                    t("Узлы «🇦🇿 АЗ» (резервирование)", "«🇦🇿 AZ» Node Redundancy"),
                    t("0 азербайджанских узлов при активном запрете DIRECT", "0 Azerbaijani nodes while Forbid DIRECT is ON"),
                    t("Добавь подписку с узлами АЗ, используй VPS в AZ или разреши DIRECT для «🇦🇿 АЗ».", "Add a subscription with AZ nodes, use an AZ VPS, or allow DIRECT for «🇦🇿 AZ»."),
                    action="subs")

        rules_dir = SUPPORT_DIR / "rules"
        rs_path = SUPPORT_DIR / "rules_status.json"
        rs_doc = {}
        if rs_path.exists():
            try:
                rs_doc = json.loads(rs_path.read_text(encoding="utf-8"))
            except Exception:
                rs_doc = {}
        srs_files = list(rules_dir.glob("*.srs")) if rules_dir.exists() else []
        mrs_files = list(rules_dir.glob("*.mrs")) if rules_dir.exists() else []
        yaml_files = list(rules_dir.glob("*.yaml")) if rules_dir.exists() else []
        last_chk = int(rs_doc.get("lastCheckedAt") or 0)
        sets_doc = rs_doc.get("sets") if isinstance(rs_doc.get("sets"), dict) else {}
        ru_src = str((sets_doc.get("ru-blocked") or {}).get("source") or "")
        offline_only = bool(rs_doc.get("offlineBootstrapOnly", False))
        stale_rules = (last_chk == 0) or offline_only or (ru_src != "remote") or ((int(time.time()) - last_chk) > 172800)
        ru_ip_nonempty = {
            ext: ((rules_dir / f"ru-blocked-ip.{ext}").exists() and (rules_dir / f"ru-blocked-ip.{ext}").stat().st_size > 0)
            for ext in ("srs", "mrs", "yaml")
        }
        if core_engine == "sing-box":
            rules_ready_cnt = len(srs_files)
            rules_ready_ok = rules_ready_cnt >= 8 and ru_ip_nonempty["srs"]
            rules_ext = ".srs"
        else:
            if len(mrs_files) >= 8:
                rules_ready_cnt = len(mrs_files)
                rules_ready_ok = ru_ip_nonempty["mrs"]
                rules_ext = ".mrs"
            else:
                rules_ready_cnt = len(yaml_files)
                rules_ready_ok = rules_ready_cnt >= 5 and ru_ip_nonempty["yaml"]
                rules_ext = ".yaml"
        if rules_ready_ok and not stale_rules:
            dt_s = datetime.datetime.fromtimestamp(last_chk).strftime("%d.%m %H:%M")
            row("rules_sync", "subs_rules", "ok", t("Чистые базы правил (.mrs / .srs)", "Clean Rule-Sets (.mrs / .srs)"),
                t(f"{rules_ready_cnt} скомпилированных баз ({rules_ext}) + ru-blocked-ip · проверка {dt_s}", f"{rules_ready_cnt} compiled sets ({rules_ext}) + ru-blocked-ip · checked {dt_s}"))
        else:
            missing_ip_note = "" if ru_ip_nonempty.get(rules_ext.lstrip("."), True) else t(" · отсутствует ru-blocked-ip", " · missing ru-blocked-ip")
            row("rules_sync", "subs_rules", "warn", t("Чистые базы правил (.mrs / .srs)", "Clean Rule-Sets (.mrs / .srs)"),
                t(f"Найдено {rules_ready_cnt} {rules_ext}{missing_ip_note} · требуется онлайн-синхронизация", f"{rules_ready_cnt} {rules_ext} found{missing_ip_note} · online sync needed"),
                t("Обнови и скомпилируй чистые базы Re-filter / CitizenLab / GeoIP.", "Sync and compile clean Re-filter / CitizenLab / GeoIP rule-sets."),
                action="rules_sync")

        # =====================================================================
        # GROUP 4: LEAKS & DNS PROTECTION
        # =====================================================================
        ip_w = fut_ext_ip.result() if fut_ext_ip else ""
        if not has_phys_net:
            row("world_ip", "leaks_dns", "standby", t("Внешний IPv4 и защита от утечки ISP", "External IPv4 & ISP Leak Check"), t("Ожидание сети", "Waiting for network"))
        elif ks_frozen and not utun:
            row("world_ip", "leaks_dns", "standby", t("Внешний IPv4 и защита от утечки ISP", "External IPv4 & ISP Leak Check"), t("Сеть заблокирована Kill Switch", "Blocked by Kill Switch"))
        elif utun:
            isp_ip = fut_isp_ip.result() if fut_isp_ip else ""
            world_route_now = str((px.get("🌍 Мир") or {}).get("now") or "") if px else ""
            if not ip_w:
                row("world_ip", "leaks_dns", "err", t("Внешний IPv4 и защита от утечки ISP", "External IPv4 & ISP Leak Check"),
                    t("Нет ответа от сервисов проверки IP", "IP check endpoints timed out"),
                    t("Почини и перезапусти ядро.", "Repair & restart core."), action="fix_core")
            elif isp_ip and ip_w == isp_ip and world_route_now != "DIRECT":
                row("world_ip", "leaks_dns", "err", t("Внешний IPv4 и защита от утечки ISP", "External IPv4 & ISP Leak Check"),
                    t(f"УТЕЧКА IP ПРОВАЙДЕРА: {ip_w}!", f"ISP IP LEAK DETECTED: {ip_w}!"),
                    t("Пересобери конфиг и перезапусти туннель.", "Rebuild profile and restart tunnel."), action="fix_core")
            else:
                row("world_ip", "leaks_dns", "ok", t("Внешний IPv4 и защита от утечки ISP", "External IPv4 & ISP Leak Check"),
                    f"{ip_w}" + (t(" · IP провайдера скрыт", " · ISP IP hidden") if isp_ip else ""))
        else:
            row("world_ip", "leaks_dns", "standby", t("Внешний IPv4 и защита от утечки ISP", "External IPv4 & ISP Leak Check"),
                t(f"{ip_w or '—'} (TUN выключен)", f"{ip_w or '—'} (TUN off)"))

        if not has_phys_net:
            row("ipv6_leak", "leaks_dns", "standby", t("Защита от IPv6", "IPv6 Protection"), t("Ожидание сети", "Waiting for network"))
        elif not utun:
            row("ipv6_leak", "leaks_dns", "standby", t("Защита от IPv6", "IPv6 Protection"), t("TUN выключен", "TUN off"))
        else:
            r_v6 = fut_ipv6.result() if fut_ipv6 else subprocess.CompletedProcess([], 1, "", "")
            ip_v6 = r_v6.stdout.strip() if r_v6.returncode == 0 else ""
            if not ip_v6 or ":" not in ip_v6:
                row("ipv6_leak", "leaks_dns", "ok", t("Защита от IPv6", "IPv6 Protection"), t("IPv6 заблокирован · утечки нет", "IPv6 blocked · no leak"))
            else:
                row("ipv6_leak", "leaks_dns", "err", t("Защита от IPv6", "IPv6 Protection"), t(f"Утечка IPv6: {ip_v6}", f"IPv6 leak: {ip_v6}"),
                    t("Пересобери конфиг ядра.", "Rebuild core config."), action="fix_core")

        rt_out = "" if _IS_SANDBOXED else run(["/sbin/route", "-n", "get", "1.1.1.1"], 4).stdout
        m_if = re.search(r"interface:\s*(\S+)", rt_out)
        def_if = m_if.group(1) if m_if else ""
        if utun:
            rt_dns_out = run(["/sbin/route", "-n", "get", "172.19.0.2"], 4).stdout
            m_dns_if = re.search(r"interface:\s*(\S+)", rt_dns_out)
            dns_if = m_dns_if.group(1) if m_dns_if else ""
            if def_if.startswith("utun") and dns_if and not dns_if.startswith("utun"):
                row("tun_route", "leaks_dns", "err", t("Маршрут системы (TUN)", "System Default Route (TUN)"),
                    t(f"DNS 172.19.0.2 идёт через {dns_if} вместо {def_if} (утечка DNS!)", f"DNS 172.19.0.2 routes through {dns_if} instead of {def_if} (DNS leak!)"),
                    t("Пересобери конфиг ядра.", "Rebuild core config."), action="fix_core")
            elif def_if.startswith("utun"):
                dns_note = f" · DNS → {dns_if}" if dns_if else ""
                row("tun_route", "leaks_dns", "ok", t("Маршрут системы (TUN)", "System Default Route (TUN)"), f"route → {def_if}{dns_note}")
            else:
                row("tun_route", "leaks_dns", "err", t("Маршрут системы (TUN)", "System Default Route (TUN)"),
                    t(f"Трафик идёт через {def_if} вместо {utun}!", f"Traffic routes through {def_if} instead of {utun}!"),
                    t("Перезапусти ядро.", "Restart core."), action="fix_core")
        else:
            row("tun_route", "leaks_dns", "standby", t("Маршрут системы (TUN)", "System Default Route (TUN)"), f"TUN off · {def_if or '?'}")

        fake_ip_ok, fake_sample = False, ""
        try:
            fake_sample = socket.gethostbyname("example.com")
            ip_obj = ipaddress.ip_address(fake_sample)
            fake_ip_ok = (ip_obj in ipaddress.ip_network("198.18.0.0/15")) or (ip_obj in ipaddress.ip_network("172.19.0.0/16"))
        except Exception:
            pass
        if utun:
            row("dns_fakeip", "leaks_dns", "ok" if fake_ip_ok else "warn", t("Защита от утечки DNS (Fake-IP)", "DNS Leak Protection (Fake-IP)"),
                f"Fake-IP ({fake_sample})" if fake_ip_ok else f"example.com → {fake_sample or '?'}",
                None if fake_ip_ok else t("Сбрось кэш DNS и перезапусти ядро.", "Flush DNS and restart core."),
                action="" if fake_ip_ok else "fix_core")
        else:
            row("dns_fakeip", "leaks_dns", "standby", t("Защита от утечки DNS (Fake-IP)", "DNS Leak Protection (Fake-IP)"), f"TUN off · {fake_sample or '—'}")

        doh_ok = fut_doh.result() if fut_doh else []
        row("doh_resolvers", "leaks_dns", "standby" if not has_phys_net else ("ok" if doh_ok else "err"),
            t("Шифрованный DoH (Control D / Rethink)", "Encrypted DoH (Control D / Rethink)"),
            t("Ожидание сети", "Waiting for network") if not has_phys_net else (", ".join(doh_ok) if doh_ok else t("DoH недоступны", "DoH unreachable")),
            None if (not has_phys_net or doh_ok) else t("Почини ядро и сбрось DNS.", "Repair core and flush DNS."),
            action="" if (not has_phys_net or doh_ok) else "fix_core")

        if not has_phys_net:
            row("voip_world", "leaks_dns", "standby",
                t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                t("Ожидание сети", "Waiting for network"))
        elif not utun:
            row("voip_world", "leaks_dns", "standby",
                t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                t("TUN выключен", "TUN off"))
        else:
            vw = fut_voip_world.result() if fut_voip_world else {"cf_ok": False, "gg_ok": False, "st2_ok": False, "wa_tcp_ok": False, "tg_tcp_ok": False, "fake_hits": []}
            stun_ok_labels = []
            if vw["cf_ok"]:
                stun_ok_labels.append("Cloudflare")
            if vw["gg_ok"]:
                stun_ok_labels.append("Google Meet")
            if vw["st2_ok"]:
                stun_ok_labels.append("Google STUN 2")
            if vw["fake_hits"]:
                row("voip_world", "leaks_dns", "warn",
                    t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                    t(f"Fake-IP в STUN/VoIP DNS ({', '.join(vw['fake_hits'])})", f"Fake-IP on STUN/VoIP DNS ({', '.join(vw['fake_hits'])})"),
                    t("Пересобери конфиг ядра и сбрось кэш DNS для Real-IP звонков.", "Rebuild core config and flush DNS cache for Real-IP calls."),
                    action="fix_core")
            elif vw["cf_ok"] and vw["gg_ok"] and vw.get("wa_tcp_ok") and vw.get("tg_tcp_ok"):
                if not vw.get("no_hijack_ok", True):
                    row("voip_world", "leaks_dns", "warn",
                        t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                        t("P2P UDP к IP РФ перехватывает сокет звонков (geoip-ru)", "Russian P2P UDP probe hijacked VoIP call socket (geoip-ru)"),
                        t("Обнови конфиг ядра (geoip-* только TCP + fallback NETWORK,udp).", "Rebuild core config (TCP-only geoip-* + NETWORK,udp fallback)."),
                        action="fix_core")
                else:
                    det = t("Real-IP + UDP STUN + WA/TG TCP ok", "Real-IP + UDP STUN + WA/TG TCP ok") + f" ({', '.join(stun_ok_labels)})"
                    row("voip_world", "leaks_dns", "ok",
                        t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                        det)
            elif stun_ok_labels or vw.get("wa_tcp_ok") or vw.get("tg_tcp_ok"):
                missing_vw = []
                if not (vw["cf_ok"] and vw["gg_ok"]):
                    missing_vw.append("STUN")
                if not vw.get("wa_tcp_ok"):
                    missing_vw.append("WhatsApp 5222/443")
                if not vw.get("tg_tcp_ok"):
                    missing_vw.append("Telegram DC")
                row("voip_world", "leaks_dns", "warn",
                    t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                    t(f"Частично ({', '.join(missing_vw) or 'STUN'})", f"Partial ({', '.join(missing_vw) or 'STUN'})"),
                    t("Проверь «Звонки Авто» / «Мир» или смени транзитный узел.", "Check «Звонки Авто» / «World» route or switch transit node."),
                    action="fix_core")
            else:
                row("voip_world", "leaks_dns", "err",
                    t("Звонки · Мир (WhatsApp / Meet / TG)", "Calls · World (WhatsApp / Meet / TG)"),
                    t("UDP STUN и WA/TG для звонков не отвечают", "UDP STUN and WA/TG call signaling timed out"),
                    t("Переключи узел в «Мир» с поддержкой UDP или пересобери ядро.", "Switch «World» node to one supporting UDP or rebuild core."),
                    action="fix_core")

        if "RU" in ctx["enabled_dirs"]:
            if not has_phys_net:
                row("voip_ru", "leaks_dns", "standby",
                    t("Звонки · РФ (Телемост / SaluteJazz)", "Calls · RU (Telemost / SaluteJazz)"),
                    t("Ожидание сети", "Waiting for network"))
            elif not utun:
                row("voip_ru", "leaks_dns", "standby",
                    t("Звонки · РФ (Телемост / SaluteJazz)", "Calls · RU (Telemost / SaluteJazz)"),
                    t("TUN выключен", "TUN off"))
            else:
                vr = fut_voip_ru.result() if fut_voip_ru else {"stun_ok": False, "stun_fake": False, "telemost_ok": False, "jazz_ok": False}
                if vr["stun_fake"]:
                    row("voip_ru", "leaks_dns", "warn",
                        t("Звонки · РФ (Телемост / SaluteJazz)", "Calls · RU (Telemost / SaluteJazz)"),
                        t("Fake-IP на STUN Яндекс (stun.rtc.yandex.net)", "Fake-IP on Yandex STUN DNS (stun.rtc.yandex.net)"),
                        t("Пересобери конфиг и сбрось DNS-кэш.", "Rebuild core config and flush DNS cache."),
                        action="fix_core")
                elif vr["stun_ok"] and vr["telemost_ok"] and vr["jazz_ok"]:
                    row("voip_ru", "leaks_dns", "ok",
                        t("Звонки · РФ (Телемост / SaluteJazz)", "Calls · RU (Telemost / SaluteJazz)"),
                        t("Real-IP + STUN Яндекс + Телемост/SaluteJazz ok", "Real-IP + Yandex STUN + Telemost/SaluteJazz ok"))
                elif vr["telemost_ok"] or vr["jazz_ok"] or vr["stun_ok"]:
                    missing_parts = []
                    if not vr["stun_ok"]:
                        missing_parts.append("STUN")
                    if not vr["telemost_ok"]:
                        missing_parts.append("Телемост" if lang != "en" else "Telemost")
                    if not vr["jazz_ok"]:
                        missing_parts.append("SaluteJazz")
                    row("voip_ru", "leaks_dns", "warn",
                        t("Звонки · РФ (Телемост / SaluteJazz)", "Calls · RU (Telemost / SaluteJazz)"),
                        t(f"Частично недоступно: {', '.join(missing_parts)}", f"Partially unreachable: {', '.join(missing_parts)}"),
                        t("Проверь маршрут «РФ» (узел РФ с UDP или другой российский сервер).", "Check «RU» route (use an RU node with UDP or switch RU server)."),
                        action="fix_core")
                else:
                    row("voip_ru", "leaks_dns", "err",
                        t("Звонки · РФ (Телемост / SaluteJazz)", "Calls · RU (Telemost / SaluteJazz)"),
                        t("Телемост / SaluteJazz / STUN Яндекс не отвечают", "Telemost / SaluteJazz / Yandex STUN unreachable"),
                        t("Переключи узел в «РФ» или пересобери конфиг ядра.", "Switch «RU» node or rebuild core config."),
                        action="fix_core")

        push_route = str(((px or {}).get("🔔 Push") or {}).get("now") or "").strip()
        if not has_phys_net:
            row("push_notify", "leaks_dns", "standby",
                t("Push-уведомления (APNs / FCM)", "Push Notifications (APNs / FCM)"),
                t("Ожидание сети", "Waiting for network"))
        elif not utun:
            row("push_notify", "leaks_dns", "standby",
                t("Push-уведомления (APNs / FCM)", "Push Notifications (APNs / FCM)"),
                t("TUN выключен", "TUN off"))
        else:
            pr = fut_push.result() if fut_push else {"apns_ok": False, "fcm_ok": False, "fake_hosts": []}
            route_sfx = f" · {push_route}" if push_route else ""
            if pr["fake_hosts"]:
                row("push_notify", "leaks_dns", "warn",
                    t("Push-уведомления (APNs / FCM)", "Push Notifications (APNs / FCM)"),
                    t(f"Fake-IP в Push DNS ({', '.join(pr['fake_hosts'])}){route_sfx}",
                      f"Fake-IP on Push DNS ({', '.join(pr['fake_hosts'])}){route_sfx}"),
                    t("Пересобери конфиг ядра и сбрось кэш DNS для Real-IP Push.", "Rebuild core config and flush DNS cache for Real-IP Push."),
                    action="fix_core")
            elif pr["apns_ok"] and pr["fcm_ok"]:
                row("push_notify", "leaks_dns", "ok",
                    t("Push-уведомления (APNs / FCM)", "Push Notifications (APNs / FCM)"),
                    f"APNs 5223 + FCM 5228 · Real-IP{route_sfx}")
            elif pr["apns_ok"] or pr["fcm_ok"]:
                miss_p = "FCM 5228" if pr["apns_ok"] else "APNs 5223"
                push_target_hint = "VPS" if routing_mode == "vps_only" else "VPN Авто"
                push_target_hint_en = "VPS" if routing_mode == "vps_only" else "VPN Auto"
                row("push_notify", "leaks_dns", "warn",
                    t("Push-уведомления (APNs / FCM)", "Push Notifications (APNs / FCM)"),
                    t(f"Частично: {miss_p} не отвечает{route_sfx}", f"Partial: {miss_p} timed out{route_sfx}"),
                    t(f"Проверь маршрут «Push» (рекомендуется {push_target_hint}).", f"Check «Push» route ({push_target_hint_en} recommended)."),
                    action="fix_core")
            else:
                push_target_hint = "VPS" if routing_mode == "vps_only" else "VPN Авто"
                push_target_hint_en = "VPS" if routing_mode == "vps_only" else "VPN Auto"
                row("push_notify", "leaks_dns", "err",
                    t("Push-уведомления (APNs / FCM)", "Push Notifications (APNs / FCM)"),
                    t(f"APNs 5223 и FCM 5228 не отвечают{route_sfx}", f"APNs 5223 & FCM 5228 unreachable{route_sfx}"),
                    t(f"Проверь «Push» (поставь {push_target_hint}) или пересобери ядро.", f"Switch «Push» to {push_target_hint_en} or rebuild core."),
                    action="fix_core")

        try:
            lh = "127.0.0.1" if _IS_SANDBOXED else socket.gethostbyname("localhost")
            row("dev_localhost", "leaks_dns", "ok" if lh == "127.0.0.1" else "err", "Dev: localhost", f"localhost → {lh}",
                None if lh == "127.0.0.1" else t("Пересобери конфиг ядра.", "Rebuild core config."), action="" if lh == "127.0.0.1" else "fix_core")
        except Exception:
            row("dev_localhost", "leaks_dns", "err", "Dev: localhost",
                t("Не удалось разрешить localhost (проверь /etc/hosts и ядро)", "Failed to resolve localhost (check /etc/hosts & core)"),
                action="fix_core")

        # =====================================================================
        # GROUP 5: BROWSERS & WEBRTC
        # =====================================================================
        if _IS_SANDBOXED:
            row("browser_sandbox", "browsers", "info", t("Браузеры и WebRTC", "Browsers & WebRTC"),
                t("Пропущено в изолированной песочнице", "Skipped in isolated sandbox"))
        else:
            if os.path.exists("/Applications/Safari.app"):
                row("browser_safari", "browsers", "ok", t("Браузер · Safari", "Browser · Safari"),
                    t("WebKit · системная защита macOS (держи Частный узел iCloud выкл.)", "WebKit · macOS system protection (keep iCloud Private Relay off)"))
            browsers = detect_browsers()
            if not browsers:
                row("browser_none", "browsers", "info", t("Сторонние браузеры", "Third-Party Browsers"),
                    t("Сторонние Chromium/Gecko браузеры не найдены", "No third-party Chromium/Gecko browsers found"))
            else:
                for bname, bid, eng in browsers:
                    safe_id = re.sub(r"[^a-zA-Z0-9_]", "_", bid)
                    if eng == "Chromium":
                        checks = [
                            ("DnsOverHttpsMode", ("off",)),
                            ("DefaultGeolocationSetting", ("2",)),
                            ("BlockThirdPartyCookies", ("1",)),
                            ("WebRtcIPHandling", ("disable_non_proxied_udp", "default_public_interface_only")),
                            ("QuicAllowed", ("0", "false")),
                        ]
                        exp_r = run(["defaults", "export", bid, "-"], 3)
                        prefs_dict = {}
                        if exp_r.returncode == 0 and exp_r.stdout:
                            try:
                                loaded_p = plistlib.loads(exp_r.stdout.encode("utf-8"))
                                if isinstance(loaded_p, dict):
                                    prefs_dict = loaded_p
                            except Exception:
                                prefs_dict = {}

                        def _pref_val(k_name: str) -> str:
                            v = prefs_dict.get(k_name)
                            if isinstance(v, bool):
                                return "1" if v else "0"
                            if v is None:
                                return ""
                            return str(v).strip().lower()

                        miss = [k for k, vals in checks if _pref_val(k) not in vals]
                        rtc = _pref_val("WebRtcIPHandling")
                        if not miss:
                            rtc_note = t("WebRTC: звонки", "WebRTC: calls") if rtc == "default_public_interface_only" else t("WebRTC: закрыт", "WebRTC: blocked")
                            row(f"browser_{safe_id}", "browsers", "ok", f"{t('Браузер', 'Browser')} · {bname[:18]}", f"Chromium · {t('политики активны', 'policies active')} ({rtc_note})")
                        else:
                            row(f"browser_{safe_id}", "browsers", "warn", f"{t('Браузер', 'Browser')} · {bname[:18]}",
                                f"Chromium · {t('не настроено', 'missing')}: {', '.join(miss)}",
                                t(f"Примени политики приватности и перезапусти {bname} (Cmd+Q).", f"Apply privacy policies and restart {bname} (Cmd+Q)."),
                                action="browsers")
                    else:
                        fp = os.path.expanduser(f"~/Library/Preferences/{bid}.plist")
                        fd = {}
                        if os.path.exists(fp):
                            try:
                                with open(fp, "rb") as fh:
                                    loaded = plistlib.load(fh)
                                    if isinstance(loaded, dict):
                                        fd = loaded
                            except Exception:
                                fd = {}
                        ok_g = (
                            bool(fd.get("EnterprisePoliciesEnabled"))
                            and (fd.get("DNSOverHTTPS") or {}).get("Enabled") is False
                            and ((fd.get("Preferences") or {}).get("network.http.http3.enabled") or {}).get("Value") is False
                        )
                        if ok_g:
                            rtc_en = ((fd.get("Preferences") or {}).get("media.peerconnection.enabled") or {}).get("Value") is True
                            rtc_note = t("WebRTC: звонки", "WebRTC: calls") if rtc_en else t("WebRTC: закрыт", "WebRTC: blocked")
                            row(f"browser_{safe_id}", "browsers", "ok", f"{t('Браузер', 'Browser')} · {bname[:18]}", f"Gecko · {t('политики активны', 'policies active')} ({rtc_note})")
                        else:
                            row(f"browser_{safe_id}", "browsers", "warn", f"{t('Браузер', 'Browser')} · {bname[:18]}",
                                f"Gecko · {t('политики не применены', 'policies not applied')}",
                                t(f"Примени политики приватности и перезапусти {bname}.", f"Apply privacy policies and restart {bname}."),
                                action="browsers")

    if args.as_json:
        payload = {
            "summary": {
                "ok": counts["ok"],
                "warn": counts["warn"],
                "err": counts["err"],
                "info": counts["info"],
                "engine": core_engine,
                "mode": routing_mode,
                "tun": utun,
            },
            "items": records,
        }
        print(json.dumps(payload, ensure_ascii=False))
        return 0

    badges = {
        "ok": (G, t("● Работает", "● Working ")),
        "warn": (Y, t("▲ Внимание", "▲ Warning ")),
        "err": (R, t("✕ Ошибка  ", "✕ Error   ")),
        "standby": (Y, t("⏸ Пауза   ", "⏸ Standby ")),
        "info": (C, t("○ Инфо    ", "○ Info    ")),
    }
    line = "─" * 74
    _dv = "0.1.4"
    for _vp in (_HERE.parent / "VERSION", _HERE / "VERSION", SUPPORT_DIR / "VERSION"):
        if _vp.exists():
            try:
                _vv = _vp.read_text(encoding="utf-8").strip().lstrip("vV")
                if _vv:
                    _dv = _vv
                    break
            except Exception:
                pass
    print(f"\n{B}  {t(f'shytokryto v{_dv} · Инфраструктурная диагностика и защита от утечек', f'shytokryto v{_dv} · Infrastructure & Leak Diagnostics')}{Z}")
    print(f"  {D}{line}{Z}")
    last_group = None
    for rec in records:
        if rec["group"] != last_group:
            last_group = rec["group"]
            print(f"\n  {B}{rec['group_title']}{Z}")
        col, label = badges[rec["status"]]
        print(f"  {col}{label}{Z}   {rec['title']:<36}  {rec['detail']}")
    print(f"\n  {D}{line}{Z}")
    print(
        f"  {t('Итого:', 'Summary:')} "
        f"{G}{t('Работает', 'Working')} {counts['ok']}{Z}  ·  "
        f"{Y}{t('Внимание', 'Warning')} {counts['warn']}{Z}  ·  "
        f"{R}{t('Ошибки', 'Errors')} {counts['err']}{Z}  ·  "
        f"{C}{t('Инфо', 'Info')} {counts['info']}{Z}"
    )
    if fixes:
        print(f"\n{B}  {t('Что стоит исправить:', 'Recommended fixes:')}{Z}")
        for idx, (_, title, fix) in enumerate(fixes, 1):
            print(f"  {idx}. {title} — {fix}")
    else:
        print(f"\n  {G}{t('Вся инфраструктура и защита от утечек в порядке.', 'All infrastructure and leak checks passed.')}{Z}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
