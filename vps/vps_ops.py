#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Shared remote VPS telemetry, Caddy/systemd/Xray provisioning templates, and version helpers."""

from __future__ import annotations

import re

VPS_TELEMETRY_PY = r"""
def _collect_telemetry(res):
    import datetime as _dt, glob as _gl, json as _j, os as _o, re as _r, shutil as _sh, ssl as _ssl, subprocess as _sp, time as _tm, urllib.request as _ur
    if _o.path.exists("/etc/os-release"):
        for ln in open("/etc/os-release", encoding="utf-8", errors="ignore"):
            if ln.startswith("PRETTY_NAME="):
                res["osPrettyName"] = ln.split("=", 1)[1].strip().strip('"')
                break
    res["cpuCores"] = max(1, int(_o.cpu_count() or 1))
    try:
        la = open("/proc/loadavg", encoding="utf-8").read().split()
        res["load1"], res["load5"], res["load15"] = float(la[0]), float(la[1]), float(la[2])
    except Exception:
        res["load1"], res["load5"], res["load15"] = 0.0, 0.0, 0.0
    try:
        mi = {}
        for ln in open("/proc/meminfo", encoding="utf-8"):
            p = ln.split(":")
            if len(p) == 2:
                mi[p[0].strip()] = int(p[1].strip().split()[0])
        mt = max(1, mi.get("MemTotal", 0))
        ma = mi.get("MemAvailable", mi.get("MemFree", 0))
        res["memTotalMb"] = mt // 1024
        res["memUsedPct"] = max(0, min(100, int(round((mt - ma) * 100.0 / mt))))
        st = mi.get("SwapTotal", 0)
        sf = mi.get("SwapFree", 0)
        res["swapUsedPct"] = max(0, min(100, int(round((st - sf) * 100.0 / st)))) if st > 0 else 0
    except Exception:
        res["memTotalMb"], res["memUsedPct"], res["swapUsedPct"] = 0, 0, 0
    try:
        sv = _o.statvfs("/")
        tot = sv.f_frsize * sv.f_blocks
        avail = sv.f_frsize * sv.f_bavail
        res["diskTotalGb"] = round(tot / (1024**3), 1)
        res["diskFreeGb"] = round(avail / (1024**3), 1)
        res["diskUsedPct"] = max(0, min(100, int(round((tot - avail) * 100.0 / max(1, tot)))))
    except Exception:
        res["diskTotalGb"], res["diskFreeGb"], res["diskUsedPct"] = 0.0, 0.0, 0
    try:
        res["uptimeSeconds"] = int(float(open("/proc/uptime", encoding="utf-8").read().split()[0]))
    except Exception:
        res["uptimeSeconds"] = 0
    res["rebootRequired"] = _o.path.exists("/var/run/reboot-required")
    def _act(n):
        try:
            return _sp.run(["systemctl", "is-active", n], text=True, capture_output=True, timeout=3).stdout.strip() == "active"
        except Exception:
            return False
    def _en(n):
        try:
            return _sp.run(["systemctl", "is-enabled", n], text=True, capture_output=True, timeout=3).stdout.strip() in ("enabled", "enabled-runtime")
        except Exception:
            return False
    res["svcXuiActive"] = _act("x-ui")
    res["svcCaddyActive"] = _act("caddy")
    res["svcHy2Active"] = _act("hysteria-server")
    res["svcSubgenActive"] = _act("shytokryto-subgen.timer")
    healed = []
    if _o.path.exists("/etc/caddy/Caddyfile") and _en("caddy") and not res["svcCaddyActive"]:
        _sp.run(["systemctl", "restart", "caddy"], stdout=_sp.DEVNULL, stderr=_sp.DEVNULL, timeout=8)
        res["svcCaddyActive"] = _act("caddy")
        if res["svcCaddyActive"]:
            healed.append("caddy")
    if _o.path.exists("/etc/hysteria/config.yaml") and _en("hysteria-server") and not res["svcHy2Active"]:
        _sp.run(["systemctl", "restart", "hysteria-server"], stdout=_sp.DEVNULL, stderr=_sp.DEVNULL, timeout=8)
        res["svcHy2Active"] = _act("hysteria-server")
        if res["svcHy2Active"]:
            healed.append("hysteria-server")
    res["servicesAutoHealed"] = healed
    res["sniCertDays"] = None
    try:
        active_dom = ""
        for _jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
            if _o.path.exists(_jp):
                try:
                    _sn = str(_j.loads(open(_jp, encoding="utf-8").read()).get("serverName") or "").strip().lower()
                    if _sn and "." in _sn:
                        active_dom = _sn
                        break
                except Exception:
                    pass
        if not active_dom and _o.path.exists("/etc/caddy/Caddyfile"):
            try:
                _cf = open("/etc/caddy/Caddyfile", encoding="utf-8", errors="ignore").read()
                _cm = _r.search(r"https://([A-Za-z0-9.-]+)", _cf)
                if _cm:
                    active_dom = _cm.group(1).strip().lower()
            except Exception:
                pass
        certs = sorted(_gl.glob("/var/lib/caddy/.local/share/caddy/certificates/*/*/*.crt"))
        if certs:
            chosen = None
            if active_dom:
                for _cp in certs:
                    _dir_n = _o.path.basename(_o.path.dirname(_cp)).lower()
                    _base_n = _o.path.basename(_cp).lower()
                    if _dir_n == active_dom or _base_n == f"{active_dom}.crt":
                        chosen = _cp
                        break
                if chosen is None:
                    for _cp in certs:
                        try:
                            _ci = _ssl._ssl._test_decode_cert(_cp)
                            _sans = [str(v).lower() for k, v in (_ci.get("subjectAltName") or ()) if k == "DNS"]
                            if active_dom in _sans:
                                chosen = _cp
                                break
                        except Exception:
                            pass
            if chosen is None:
                chosen = max(certs, key=lambda p: _o.path.getmtime(p))
            info = _ssl._ssl._test_decode_cert(chosen)
            na = info.get("notAfter")
            if na:
                exp = _dt.datetime.strptime(na, "%b %d %H:%M:%S %Y %Z").replace(tzinfo=_dt.timezone.utc)
                res["sniCertDays"] = (exp - _dt.datetime.now(_dt.timezone.utc)).days
    except Exception:
        pass
    try:
        sr = _sp.run(["systemctl", "show", "-p", "Result", "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3).stdout.strip()
        res["subgenFailed"] = bool(sr and sr not in ("success", ""))
    except Exception:
        res["subgenFailed"] = False
    res["subgenUsingCache"] = False
    res["subgenStale"] = False
    res["missingRemoteProfiles"] = False
    sub_ts = 0
    try:
        ps_p = "/etc/shytokryto/provider_status.json"
        if _o.path.exists(ps_p):
            ps_j = _j.loads(open(ps_p, encoding="utf-8").read())
            res["subgenUsingCache"] = bool(ps_j.get("usedCacheFallback"))
            sub_ts = max(sub_ts, int(ps_j.get("lastLiveSuccessAt") or 0), int(ps_j.get("updatedAt") or 0))
        svc_ts = 0
        try:
            ex_u = _sp.run(["systemctl", "show", "-p", "ExecMainExitTimestamp", "--timestamp=unix", "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3)
            if ex_u.returncode == 0:
                raw_u = ex_u.stdout.strip().lstrip("@")
                if raw_u and _r.match(r"^\d+(?:\.\d+)?$", raw_u):
                    svc_ts = int(float(raw_u))
            if svc_ts <= 0:
                ex_p = _sp.run(["systemctl", "show", "-p", "ExecMainExitTimestamp", "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3).stdout.strip()
                if ex_p and ex_p not in ("n/a", "0"):
                    if ex_p.isdigit():
                        svc_ts = int(ex_p) // 1000000 if int(ex_p) > 10**12 else int(ex_p)
                    else:
                        dt_r = _sp.run(["date", "-d", ex_p, "+%s"], text=True, capture_output=True, timeout=3)
                        if dt_r.returncode == 0 and dt_r.stdout.strip().isdigit():
                            svc_ts = int(dt_r.stdout.strip())
        except Exception:
            pass
        sub_ts = max(sub_ts, svc_ts)
        _sp_bin = "/usr/local/bin/shytokryto-subgen.py"
        _missing_any = False
        for _pfp in _gl.glob("/etc/shytokryto/profiles/*.json"):
            try:
                _po = _j.loads(open(_pfp, encoding="utf-8").read())
                _op = str(_po.get("outputPath") or "")
                _om = str(_po.get("outputMihomoPath") or "")
                _is_vps_only_p = str(_po.get("routingMode") or "").strip() == "vps_only"
                _need_gen = (_op and (not _o.path.exists(_op) or _o.path.getsize(_op) < 64)) or (_om and (not _o.path.exists(_om) or _o.path.getsize(_om) < 64))
                if _need_gen and _o.path.exists(_sp_bin) and (_is_vps_only_p or _o.path.exists("/etc/shytokryto/provider_cache.json")):
                    _sp_cmd = ["/usr/bin/python3", _sp_bin, "--config", _pfp, "--offline-cache", "--mobile"]
                    if _o.path.exists("/etc/shytokryto/provider_cache.json"):
                        _sp_cmd += ["--cache", "/etc/shytokryto/provider_cache.json"]
                    _sp.run(_sp_cmd, stdout=_sp.DEVNULL, stderr=_sp.DEVNULL, timeout=15)
                if (_op and (not _o.path.exists(_op) or _o.path.getsize(_op) < 64)) or (_om and (not _o.path.exists(_om) or _o.path.getsize(_om) < 64)):
                    _missing_any = True
            except Exception:
                pass
        res["missingRemoteProfiles"] = _missing_any
        outs = _gl.glob("/var/www/shytokryto/sub-*/sing-box.json")
        if outs:
            mt = max(int(_o.path.getmtime(_op)) for _op in outs)
            sub_ts = max(sub_ts, mt)
        if sub_ts > 0:
            res["subgenStale"] = (int(_tm.time() - sub_ts) > 10800)
    except Exception:
        pass
    if sub_ts > 0:
        res["subgenUpdatedAt"] = sub_ts
    res["aptUpgradable"], res["aptSecurity"] = 0, 0
    if _sh.which("apt-get"):
        try:
            ao = _sp.run(["apt-get", "-s", "-o", "Debug::NoLocking=true", "upgrade"], text=True, capture_output=True, timeout=6).stdout
            inst = [ln for ln in ao.splitlines() if ln.startswith("Inst ")]
            res["aptUpgradable"] = len(inst)
            res["aptSecurity"] = sum(1 for ln in inst if "security" in ln.lower())
        except Exception:
            pass
    res["xuiVersion"], res["xuiLatestVersion"] = "", ""
    res["hy2Version"], res["hy2LatestVersion"] = "", ""
    res["caddyVersion"] = ""
    if _o.path.exists("/usr/local/x-ui/x-ui"):
        xo = _sp.run(["/usr/local/x-ui/x-ui", "-v"], text=True, capture_output=True, timeout=3).stdout
        m = _r.search(r"(\d+\.\d+(?:\.\d+)?)", xo)
        res["xuiVersion"] = m.group(1) if m else ""
    if _o.path.exists("/usr/local/bin/hysteria"):
        ho = _sp.run(["/usr/local/bin/hysteria", "version"], text=True, capture_output=True, timeout=3).stdout
        m = _r.search(r"v?(\d+\.\d+\.\d+)", ho)
        res["hy2Version"] = m.group(1) if m else ""
    if _sh.which("caddy"):
        co = _sp.run(["caddy", "version"], text=True, capture_output=True, timeout=3).stdout
        m = _r.search(r"v?(\d+\.\d+\.\d+)", co)
        res["caddyVersion"] = m.group(1) if m else ""
    def _gh_tag(repo):
        try:
            rq = _ur.Request(f"https://api.github.com/repos/{repo}/releases/latest", headers={"User-Agent": "shytokryto/0.1.0"})
            with _ur.urlopen(rq, timeout=3.5) as rp:
                tg = str(_j.loads(rp.read().decode("utf-8", errors="ignore")).get("tag_name") or "")
                m = _r.search(r"(\d+\.\d+(?:\.\d+)?)", tg)
                return m.group(1) if m else ""
        except Exception:
            return ""
    if res["xuiVersion"]:
        res["xuiLatestVersion"] = _gh_tag("MHSanaei/3x-ui")
    if res["hy2Version"]:
        res["hy2LatestVersion"] = _gh_tag("apernet/hysteria")
"""

VPS_PUSH_REMOTE_PY = r"""
import base64, glob, grp, json, os, re, shutil, sqlite3, subprocess, sys
d = json.loads(sys.stdin.read())
client_instance_id = "".join(c for c in str(d.pop("clientInstanceId", "") or "").lower() if c.isalnum() or c in "_-")
scr = d.pop("subgenScript", "")
rscr = d.pop("rulesSyncScript", "")
sys_c = d.pop("sysctlConf", "")
seed_raw = d.pop("seedNodesRaw", "")
per_sub_caches = d.pop("perSubCaches", {}) or {}
compiled_srs_b64 = d.pop("compiledSrsBase64", {}) or {}
profiles = d.pop("profiles", []) or []
active_tokens = set(d.pop("activeTokens", []) or [])
os.makedirs("/etc/shytokryto", exist_ok=True)
sshd_dir = "/etc/ssh/sshd_config.d"
old_sshd = os.path.join(sshd_dir, "99-shytokryto.conf")
new_sshd = os.path.join(sshd_dir, "00-shytokryto.conf")
if os.path.exists(old_sshd) and os.path.exists("/root/.ssh/authorized_keys") and os.path.getsize("/root/.ssh/authorized_keys") > 0:
    try:
        old_raw = open(old_sshd, encoding="utf-8", errors="ignore").read()
        had_new = os.path.exists(new_sshd)
        prev_new = open(new_sshd, encoding="utf-8", errors="ignore").read() if had_new else ""
        if not had_new:
            open(new_sshd + ".tmp", "w", encoding="utf-8").write(old_raw)
            os.chmod(new_sshd + ".tmp", 0o644)
            os.replace(new_sshd + ".tmp", new_sshd)
        os.unlink(old_sshd)
        os.makedirs("/run/sshd", exist_ok=True)
        if subprocess.run(["sshd", "-t"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
            subprocess.run(["systemctl", "reload", "ssh"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["systemctl", "reload", "sshd"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            open(old_sshd, "w", encoding="utf-8").write(old_raw)
            if not had_new and os.path.exists(new_sshd):
                os.unlink(new_sshd)
            elif had_new:
                open(new_sshd, "w", encoding="utf-8").write(prev_new)
    except Exception:
        pass
if seed_raw:
    try:
        arr = json.loads(seed_raw)
        if isinstance(arr, list) and arr:
            cp = "/etc/shytokryto/provider_cache.json"
            open(cp + ".tmp", "w", encoding="utf-8").write(json.dumps(arr, ensure_ascii=False))
            os.chmod(cp + ".tmp", 0o600)
            os.replace(cp + ".tmp", cp)
    except Exception:
        pass
for cname, craw in per_sub_caches.items():
    safe_n = "".join(c for c in str(cname) if c.isalnum() or c in "._-")
    if safe_n.startswith("provider_cache_") and safe_n.endswith(".json") and craw:
        try:
            cp_s = os.path.join("/etc/shytokryto", safe_n)
            open(cp_s + ".tmp", "w", encoding="utf-8").write(str(craw))
            os.chmod(cp_s + ".tmp", 0o600)
            os.replace(cp_s + ".tmp", cp_s)
        except Exception:
            pass
sp = "/usr/local/bin/shytokryto-subgen.py"
if scr and (not os.path.exists(sp) or open(sp, "r", encoding="utf-8", errors="ignore").read() != scr):
    if os.path.exists(sp) and not os.path.exists(sp + ".shytokryto.bak"):
        shutil.copy2(sp, sp + ".shytokryto.bak")
    tmp = sp + ".tmp"
    open(tmp, "w", encoding="utf-8").write(scr)
    os.chmod(tmp, 0o755)
    os.replace(tmp, sp)
rsp = "/usr/local/bin/shytokryto-rules-sync.py"
if rscr and (not os.path.exists(rsp) or open(rsp, "r", encoding="utf-8", errors="ignore").read() != rscr):
    tmp_r = rsp + ".tmp"
    open(tmp_r, "w", encoding="utf-8").write(rscr)
    os.chmod(tmp_r, 0o755)
    os.replace(tmp_r, rsp)
sc = "/etc/sysctl.d/99-shytokryto.conf"
if sys_c and os.path.isdir("/etc/sysctl.d"):
    try:
        mem_raw = open("/proc/meminfo", "r", encoding="utf-8", errors="ignore").read()
        mem_m = re.search(r"(?m)^MemTotal:\s*(\d+)\s+kB", mem_raw)
        if mem_m and (int(mem_m.group(1)) // 1024) < 900:
            sys_c = sys_c.replace("16777216", "4194304")
    except Exception:
        pass
    old_sc = open(sc, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(sc) else ""
    if old_sc != sys_c:
        if os.path.exists(sc) and not os.path.exists(sc + ".shytokryto.bak"):
            shutil.copy2(sc, sc + ".shytokryto.bak")
        open(sc, "w", encoding="utf-8").write(sys_c)
        subprocess.run(["sysctl", "--system"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
caddy_f = "/etc/caddy/Caddyfile"
if os.path.exists(caddy_f):
    try:
        craw = open(caddy_f, "r", encoding="utf-8", errors="ignore").read()
        new_craw = craw
        new_craw = re.sub(
            r"(?m)^(http://[^\s{]+\s*\{\n)(?!\s*header -Server\b)(\t+redir )",
            r"\1\theader -Server\n\2",
            new_craw,
            count=1,
        )
        if "|Meta)" in new_craw:
            new_craw = new_craw.replace("|Meta)", ")")
        for _old_pui in ('profile-update-interval "1"', 'profile-update-interval "24"'):
            if _old_pui in new_craw:
                new_craw = new_craw.replace(_old_pui, 'profile-update-interval "3"')
        if 'profile-update-interval' not in new_craw and '\t@subjson path /sub-*/*.json' in new_craw:
            if '@sub path' not in new_craw:
                sub_hdrs = (
                    '\t@sub path /sub-*/*\n'
                    '\theader @sub X-Robots-Tag "noindex, nofollow"\n'
                    '\theader @sub profile-update-interval "3"\n'
                    '\theader @sub profile-title "shytokryto"\n'
                    '\t@subjson path /sub-*/*.json'
                )
            else:
                sub_hdrs = (
                    '\theader @sub X-Robots-Tag "noindex, nofollow"\n'
                    '\theader @sub profile-update-interval "3"\n'
                    '\theader @sub profile-title "shytokryto"\n'
                    '\t@subjson path /sub-*/*.json'
                )
            new_craw = new_craw.replace('\t@subjson path /sub-*/*.json', sub_hdrs, 1)
        old_ios_matchers = (
            (
                "\t@sb_ios {\n"
                "\t\tpath_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box(?:-ios)?\\.json|mihomo(?:-ios)?\\.yaml)$\n"
                "\t\theader_regexp User-Agent (?i)\\bSFI\\b\n"
                "\t\tfile {re.sbios.1}/sing-box-ios.json\n"
                "\t}\n"
                "\trewrite @sb_ios {re.sbios.1}/sing-box-ios.json\n"
            ),
            (
                "\t@sb_ios {\n"
                "\t\tpath_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box\\.json|mihomo\\.yaml)$\n"
                "\t\theader_regexp User-Agent (?i)\\bSFI\\b\n"
                "\t\tfile {re.sbios.1}/sing-box-ios.json\n"
                "\t}\n"
                "\trewrite @sb_ios {re.sbios.1}/sing-box-ios.json\n"
            ),
        )
        ios_matcher_def = (
            "\t@sb_ios {\n"
            "\t\tpath_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box(?:-ios)?\\.json|mihomo(?:-ios)?\\.yaml)$\n"
            "\t\theader_regexp User-Agent (?i)\\b(?:SFI|SFT)\\b\n"
            "\t}\n"
        )
        mh_ios_matcher_def = (
            "\t@mh_ios {\n"
            "\t\tpath_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo(?:-ios)?\\.yaml|sing-box(?:-ios)?\\.json)$\n"
            "\t\theader_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\\r\\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))\n"
            "\t}\n"
        )
        sb_ios_route_blk = (
            "\t\troute @sb_ios {\n"
            "\t\t\ttry_files {re.sbios.1}/sing-box-ios.json {re.sbios.1}/sing-box.json\n"
            "\t\t}\n"
        )
        mh_ios_route_blk = (
            "\t\troute @mh_ios {\n"
            "\t\t\ttry_files {re.mhios.1}/mihomo-ios.yaml {re.mhios.1}/mihomo.yaml\n"
            "\t\t}\n"
        )
        old_ios_route = (
            "\troute @sb_ios {\n"
            "\t\ttry_files {re.sbios.1}/sing-box-ios.json {re.sbios.1}/sing-box.json\n"
            "\t}\n"
        )
        ios_matcher = ios_matcher_def + mh_ios_matcher_def + old_ios_route
        for _oim in old_ios_matchers:
            if _oim in new_craw:
                new_craw = new_craw.replace(_oim, ios_matcher, 1)
        if "@sb_ua_wrong" not in new_craw and "\troot * /var/www/shytokryto" in new_craw:
            ua_block = (
                ios_matcher
                + "\t@sb_ua_wrong {\n"
                + "\t\tpath_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo(?:-ios)?\\.yaml$\n"
                + "\t\theader_regexp User-Agent (?i)(sing-box|SFI|SFA|SFM|SFT)\n"
                + "\t}\n"
                + "\trewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json\n"
                + "\t@mh_ua_wrong {\n"
                + "\t\tpath_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box(?:-ios)?\\.json$\n"
                + "\t\theader_regexp User-Agent (?i)(Clash|Mihomo|Rabbit-?Hole|FlClash)\n"
                + "\t}\n"
                + "\trewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml\n"
                + "\troot * /var/www/shytokryto"
            )
            new_craw = new_craw.replace("\troot * /var/www/shytokryto", ua_block, 1)
        elif "@sb_ios" not in new_craw and "\t@sb_ua_wrong {" in new_craw:
            new_craw = new_craw.replace("\t@sb_ua_wrong {", ios_matcher + "\t@sb_ua_wrong {", 1)
        if "@mh_ios" not in new_craw and "\t@sb_ua_wrong {" in new_craw:
            new_craw = new_craw.replace("\t@sb_ua_wrong {", mh_ios_matcher_def + "\t@sb_ua_wrong {", 1)
        for old_rx, new_rx in (
            ("header_regexp User-Agent (?i)\\bSFI\\b", "header_regexp User-Agent (?i)\\b(?:SFI|SFT)\\b"),
            ("path_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box\\.json|mihomo\\.yaml)$", "path_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box(?:-ios)?\\.json|mihomo(?:-ios)?\\.yaml)$"),
            ("path_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo\\.yaml|sing-box\\.json)$", "path_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo(?:-ios)?\\.yaml|sing-box(?:-ios)?\\.json)$"),
            ("path_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo\\.yaml$", "path_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo(?:-ios)?\\.yaml$"),
            ("path_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box\\.json$", "path_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box(?:-ios)?\\.json$"),
            ("header_regexp User-Agent (?i)(?:Stash|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))", "header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\\r\\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))"),
            ("header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))", "header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\\r\\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\\r\\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\\s]+\\s+platform/ios|(?:Clash|Mihomo)[^\\r\\n]*(?:iPhone|iPad|platform/ios|\\biOS\\b))"),
            ("header_regexp User-Agent (?i)(Clash|Mihomo|Stash|FlClash)", "header_regexp User-Agent (?i)(Clash|Mihomo|Rabbit-?Hole|FlClash)"),
        ):
            if old_rx in new_craw:
                new_craw = new_craw.replace(old_rx, new_rx)
        if "\troute {\n" not in new_craw and "\troot * /var/www/shytokryto\n\tfile_server" in new_craw and "@sb_ua_wrong" in new_craw:
            json_hdr = '\theader @subjson Content-Type "application/json; charset=utf-8"\n'
            yaml_hdr = '\theader @subyaml Content-Type "text/yaml; charset=utf-8"\n'
            sb_rw = '\trewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json\n'
            mh_rw = '\trewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml\n'
            route_body = []
            if old_ios_route in new_craw:
                new_craw = new_craw.replace(old_ios_route, "", 1)
                route_body.append(sb_ios_route_blk)
                route_body.append(mh_ios_route_blk)
            if sb_rw in new_craw:
                new_craw = new_craw.replace(sb_rw, "", 1)
                route_body.append("\t\trewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json\n")
            if mh_rw in new_craw:
                new_craw = new_craw.replace(mh_rw, "", 1)
                route_body.append("\t\trewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml\n")
            if json_hdr in new_craw or "\t@subjson " in new_craw:
                new_craw = new_craw.replace(json_hdr, "", 1)
                route_body.append('\t\theader @subjson Content-Type "application/json; charset=utf-8"\n')
            if yaml_hdr in new_craw or "\t@subyaml " in new_craw:
                new_craw = new_craw.replace(yaml_hdr, "", 1)
                route_body.append('\t\theader @subyaml Content-Type "text/yaml; charset=utf-8"\n')
            route_body.append("\t\tfile_server")
            route_block = "\troot * /var/www/shytokryto\n\troute {\n" + "".join(route_body) + "\n\t}"
            new_craw = new_craw.replace("\troot * /var/www/shytokryto\n\tfile_server", route_block, 1)
        elif "\troute {\n" in new_craw and "route @mh_ios" not in new_craw and sb_ios_route_blk in new_craw:
            new_craw = new_craw.replace(sb_ios_route_blk, sb_ios_route_blk + mh_ios_route_blk, 1)
        titles_f = "/etc/caddy/shytokryto-titles.caddy"
        if not os.path.exists(titles_f):
            open(titles_f, "w", encoding="utf-8").write("# Managed by shytokryto-subgen.py\n")
            os.chmod(titles_f, 0o644)
        if "shytokryto-titles.caddy" not in new_craw and '\theader @sub profile-title "shytokryto"\n' in new_craw:
            new_craw = new_craw.replace(
                '\theader @sub profile-title "shytokryto"\n',
                '\theader @sub profile-title "shytokryto"\n\timport /etc/caddy/shytokryto-titles.caddy\n',
                1,
            )
        if new_craw != craw:
            shutil.copy2(caddy_f, caddy_f + ".ua.bak")
            open(caddy_f, "w", encoding="utf-8").write(new_craw)
            val = subprocess.run(["caddy", "validate", "--config", caddy_f, "--adapter", "caddyfile"], capture_output=True)
            if val.returncode == 0:
                subprocess.run(["systemctl", "reload", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            else:
                shutil.copy2(caddy_f + ".ua.bak", caddy_f)
    except Exception:
        pass
www_root = "/var/www/shytokryto"
base_sub_cfg = {}
for cand_path in ("/root/shytokryto-server-export.json", "/etc/shytokryto/subgen.json"):
    if os.path.exists(cand_path):
        try:
            loaded = json.load(open(cand_path, encoding="utf-8"))
            if isinstance(loaded, dict):
                for bk, bv in loaded.items():
                    if bv not in (None, ""):
                        base_sub_cfg[bk] = bv
        except Exception:
            pass
if os.path.isdir(www_root):
    www_rules = os.path.join(www_root, "rules")
    os.makedirs(www_rules, exist_ok=True)
    os.chmod(www_rules, 0o755)
    for rname, rb64 in compiled_srs_b64.items():
        safe_rn = "".join(c for c in str(rname) if c.isalnum() or c in "._-")
        if safe_rn.endswith((".srs", ".mrs")) and rb64:
            try:
                raw_srs = base64.b64decode(rb64)
                dst_srs = os.path.join(www_rules, safe_rn)
                open(dst_srs + ".tmp", "wb").write(raw_srs)
                os.chmod(dst_srs + ".tmp", 0o644)
                os.replace(dst_srs + ".tmp", dst_srs)
            except Exception:
                pass
if os.path.exists(rsp) and os.path.isdir(www_root):
    if not os.path.exists(os.path.join(www_root, "rules", "ru-blocked.yaml")) or not os.path.exists(os.path.join(www_root, "rules", "geoip-ru.mrs")):
        subprocess.run(["/usr/bin/python3", rsp, "--out-dir", os.path.join(www_root, "rules"), "--status", "/etc/shytokryto/rules_status.json", "--public"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subgen_svc_p = "/etc/systemd/system/shytokryto-subgen.service"
hourly_p = "/usr/local/bin/shytokryto-subgen-hourly.sh"
if os.path.exists(subgen_svc_p):
    hourly_sh = (
        "#!/usr/bin/env bash\n"
        "exec 9>/run/shytokryto-subgen.lock\n"
        "flock -w 120 9 || exit 0\n"
        "FAILED=0\n"
        "link_rules_dirs() {\n"
        "  shopt -s nullglob\n"
        "  for d in /var/www/shytokryto/sub-*; do\n"
        "    if [ -d \"$d\" ]; then\n"
        "      mkdir -p \"$d/rules\"\n"
        "      for rf in \"$d/rules\"/*.srs \"$d/rules\"/*.mrs \"$d/rules\"/*.yaml; do\n"
        "        [ -e \"$rf\" ] || continue\n"
        "        [ -e \"/var/www/shytokryto/rules/$(basename \"$rf\")\" ] || rm -f \"$rf\"\n"
        "      done\n"
        "      local files=(/var/www/shytokryto/rules/*.srs /var/www/shytokryto/rules/*.mrs /var/www/shytokryto/rules/*.yaml)\n"
        "      [ \"${#files[@]}\" -gt 0 ] && ln -f \"${files[@]}\" \"$d/rules/\" 2>/dev/null || true\n"
        "    fi\n"
        "  done\n"
        "  shopt -u nullglob\n"
        "}\n"
        "NEED_RULES=0\n"
        "if [ ! -f /etc/shytokryto/rules_status.json ] || [ ! -f /var/www/shytokryto/rules/ru-blocked.yaml ] || [ ! -f /var/www/shytokryto/rules/ru-blocked-ip.srs ] || [ ! -f /var/www/shytokryto/rules/ru-blocked-ip.mrs ] || [ ! -f /var/www/shytokryto/rules/category-ru.mrs ] || [ ! -f /var/www/shytokryto/rules/geoip-ru.srs ] || [ ! -f /var/www/shytokryto/rules/geoip-ru.mrs ]; then\n"
        "  NEED_RULES=1\n"
        "else\n"
        "  NOW_TS=$(date +%s)\n"
        "  RS_TS=$(stat -c %Y /etc/shytokryto/rules_status.json 2>/dev/null || echo 0)\n"
        "  if [ $((NOW_TS - RS_TS)) -ge 72000 ]; then\n"
        "    NEED_RULES=1\n"
        "  fi\n"
        "fi\n"
        "if [ \"$NEED_RULES\" = \"1\" ] && [ -x /usr/local/bin/shytokryto-rules-sync.py ]; then\n"
        "  /usr/bin/python3 /usr/local/bin/shytokryto-rules-sync.py --out-dir /var/www/shytokryto/rules --status /etc/shytokryto/rules_status.json --public || FAILED=1\n"
        "fi\n"
        "link_rules_dirs\n"
        "if [ -f /etc/shytokryto/subgen.json ]; then\n"
        "  /usr/bin/python3 /usr/local/bin/shytokryto-subgen.py --config /etc/shytokryto/subgen.json --reuse-recent-cache 180 --mobile || FAILED=1\n"
        "fi\n"
        "for f in /etc/shytokryto/profiles/*.json; do\n"
        "  if [ -f \"$f\" ]; then\n"
        "    /usr/bin/python3 /usr/local/bin/shytokryto-subgen.py --config \"$f\" --cache /etc/shytokryto/provider_cache.json --reuse-recent-cache 180 --mobile || FAILED=1\n"
        "  fi\n"
        "done\n"
        "link_rules_dirs\n"
        "exit \"$FAILED\"\n"
    )
    if not os.path.exists(hourly_p) or open(hourly_p, "r", encoding="utf-8", errors="ignore").read() != hourly_sh:
        open(hourly_p + ".tmp", "w", encoding="utf-8").write(hourly_sh)
        os.chmod(hourly_p + ".tmp", 0o755)
        os.replace(hourly_p + ".tmp", hourly_p)
    cur_svc = open(subgen_svc_p, "r", encoding="utf-8", errors="ignore").read()
    if ("shytokryto-subgen-hourly.sh" not in cur_svc) or ("TimeoutStartSec=300" not in cur_svc):
        new_svc = (
            "[Unit]\n"
            "Description=Generate shytokryto sing-box & Mihomo Remote Profiles\n"
            "After=network-online.target\n"
            "Wants=network-online.target\n\n"
            "[Service]\n"
            "Type=oneshot\n"
            "TimeoutStartSec=300\n"
            "ExecStart=/usr/local/bin/shytokryto-subgen-hourly.sh\n"
        )
        open(subgen_svc_p + ".tmp", "w", encoding="utf-8").write(new_svc)
        os.chmod(subgen_svc_p + ".tmp", 0o644)
        os.replace(subgen_svc_p + ".tmp", subgen_svc_p)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
subgen_tmr_p = "/etc/systemd/system/shytokryto-subgen.timer"
if os.path.exists(subgen_tmr_p):
    cur_tmr = open(subgen_tmr_p, "r", encoding="utf-8", errors="ignore").read()
    want_tmr = (
        "[Unit]\n"
        "Description=Hourly refresh of shytokryto sing-box & Mihomo Remote Profiles\n\n"
        "[Timer]\n"
        "OnCalendar=hourly\n"
        "RandomizedDelaySec=5m\n"
        "Persistent=true\n\n"
        "[Install]\n"
        "WantedBy=timers.target\n"
    )
    if cur_tmr != want_tmr:
        open(subgen_tmr_p + ".tmp", "w", encoding="utf-8").write(want_tmr)
        os.chmod(subgen_tmr_p + ".tmp", 0o644)
        os.replace(subgen_tmr_p + ".tmp", subgen_tmr_p)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["systemctl", "restart", "shytokryto-subgen.timer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
jconf_p = "/etc/systemd/journald.conf.d/99-shytokryto.conf"
is_nologs = os.path.exists(jconf_p) and ("Storage=volatile" in open(jconf_p, "r", encoding="utf-8", errors="ignore").read())
hy_nolog_dir = "/etc/systemd/system/hysteria-server.service.d"
hy_nolog_f = os.path.join(hy_nolog_dir, "nologs.conf")
if is_nologs and os.path.exists("/etc/hysteria/config.yaml"):
    want_dropin = "[Service]\nStandardOutput=null\nStandardError=null\nLimitNOFILE=524288\n"
    cur_dropin = open(hy_nolog_f, "r", encoding="utf-8", errors="ignore").read() if os.path.exists(hy_nolog_f) else ""
    if cur_dropin != want_dropin:
        os.makedirs(hy_nolog_dir, exist_ok=True)
        open(hy_nolog_f, "w", encoding="utf-8").write(want_dropin)
        subprocess.run(["systemctl", "daemon-reload"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["journalctl", "--rotate"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["journalctl", "--vacuum-time=1s"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
want_xray_dns = {
    "hosts": {
        "sky.rethinkdns.com": "172.67.70.254",
        "p0.freedns.controld.com": "76.76.2.11",
    },
    "servers": [
        {
            "address": "https+local://p0.freedns.controld.com/p0",
            "domains": [
                "domain:instagram.com",
                "domain:instagr.am",
                "domain:ig.me",
                "domain:cdninstagram.com",
                "domain:fbcdn.net",
                "domain:facebook.com",
                "domain:facebook.net",
                "domain:fb.com",
                "domain:fb.me",
                "domain:fb.watch",
                "domain:fb.gg",
                "domain:fbsbx.com",
                "domain:m.me",
                "domain:threads.net",
                "domain:threads.com",
                "domain:messenger.com",
                "domain:meta.com",
            ],
        },
        "https+local://sky.rethinkdns.com/dns-query",
        "https+local://p0.freedns.controld.com/p0",
    ],
    "queryStrategy": "UseIPv4",
}
want_xray_log = {"loglevel": "none", "access": "none", "error": "none", "dnsLog": False}
xui_db = "/etc/x-ui/x-ui.db"
if os.path.exists(xui_db):
    con_x_ro = None
    con_x = None
    stopped_x = False
    try:
        con_x_ro = sqlite3.connect(f"file:{xui_db}?mode=ro", uri=True)
        row_x = con_x_ro.execute("SELECT value FROM settings WHERE key=?", ("xrayTemplateConfig",)).fetchone()
        con_x_ro.close()
        con_x_ro = None
        if row_x and row_x[0]:
            tpl_x = json.loads(row_x[0])
            if isinstance(tpl_x, dict):
                cur_dns = tpl_x.get("dns")
                cur_srv = cur_dns.get("servers") if isinstance(cur_dns, dict) else None
                cur_hosts = cur_dns.get("hosts") if isinstance(cur_dns, dict) else None
                is_legacy_shytokryto_dns = (
                    isinstance(cur_dns, dict)
                    and isinstance(cur_hosts, dict)
                    and cur_hosts.get("sky.rethinkdns.com") == "172.67.70.254"
                    and (
                        cur_srv in (
                            ["https+local://p0.freedns.controld.com/p0", "https+local://sky.rethinkdns.com/dns-query"],
                            ["https+local://sky.rethinkdns.com/dns-query", "https+local://p0.freedns.controld.com/p0"],
                        )
                        or (
                            isinstance(cur_srv, list)
                            and len(cur_srv) == 3
                            and isinstance(cur_srv[0], dict)
                            and cur_srv[0].get("address") == "https+local://p0.freedns.controld.com/p0"
                            and cur_srv[1:] == want_xray_dns["servers"][1:]
                            and cur_dns != want_xray_dns
                        )
                    )
                )
                changed_x = False
                if is_legacy_shytokryto_dns or cur_dns is None:
                    changed_x = True
                if is_nologs and tpl_x.get("log") != want_xray_log:
                    changed_x = True
                if changed_x:
                    subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    stopped_x = True
                    con_x = sqlite3.connect(xui_db)
                    row_rw = con_x.execute("SELECT value FROM settings WHERE key=?", ("xrayTemplateConfig",)).fetchone()
                    tpl_rw = json.loads(row_rw[0]) if row_rw and row_rw[0] else {}
                    if isinstance(tpl_rw, dict):
                        cur_dns_rw = tpl_rw.get("dns")
                        if is_legacy_shytokryto_dns or cur_dns_rw is None:
                            tpl_rw["dns"] = want_xray_dns
                        if is_nologs and tpl_rw.get("log") != want_xray_log:
                            tpl_rw["log"] = want_xray_log
                        new_tpl = json.dumps(tpl_rw)
                        con_x.execute("DELETE FROM settings WHERE key=?", ("xrayTemplateConfig",))
                        con_x.execute("INSERT INTO settings(key, value) VALUES (?, ?)", ("xrayTemplateConfig", new_tpl))
                        con_x.commit()
    except Exception:
        pass
    finally:
        for _c in (con_x_ro, con_x):
            if _c is not None:
                try: _c.close()
                except Exception: pass
        if stopped_x:
            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
hy_cfg = "/etc/hysteria/config.yaml"
if os.path.exists(hy_cfg):
    try:
        hy_raw = open(hy_cfg, "r", encoding="utf-8", errors="ignore").read()
        new_hy_res = "resolver:\n  type: https\n  https:\n    addr: 76.76.2.11:443\n    sni: p0.freedns.controld.com"
        hy_new = re.sub(
            r"resolver:\s*\n\s+type:\s*https\s*\n\s+https:\s*\n\s+addr:\s*172\.67\.70\.254:443\s*\n\s+sni:\s*sky\.rethinkdns\.com",
            new_hy_res,
            hy_raw,
            count=1,
        )
        if hy_new != hy_raw:
            open(hy_cfg + ".tmp", "w", encoding="utf-8").write(hy_new)
            try:
                hy_gid = grp.getgrnam("hysteria").gr_gid
                os.chown(hy_cfg + ".tmp", 0, hy_gid)
                os.chmod(hy_cfg + ".tmp", 0o640)
            except KeyError:
                os.chown(hy_cfg + ".tmp", 0, 0)
                os.chmod(hy_cfg + ".tmp", 0o600)
            os.replace(hy_cfg + ".tmp", hy_cfg)
            subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass
prof_dir = "/etc/shytokryto/profiles"
os.makedirs(prof_dir, exist_ok=True)
os.chmod(prof_dir, 0o700)
keep_pf = set()
my_pids = set()
def _nonempty_cache_list(p_str):
    if not os.path.exists(p_str):
        return False
    try:
        v = json.loads(open(p_str, encoding="utf-8").read())
        return isinstance(v, list) and len(v) > 0
    except Exception:
        return False

enabled_subs = [
    s for s in (d.get("subscriptions") or [])
    if isinstance(s, dict) and s.get("enabled", True) is not False and str(s.get("url") or "").strip().startswith(("http://", "https://"))
]
cache_file = "/etc/shytokryto/provider_cache.json"
if enabled_subs:
    all_subs_cached = True
    for s in enabled_subs:
        sid = str(s.get("id") or "").strip()
        if sid:
            safe_id = re.sub(r"[^A-Za-z0-9._-]", "_", sid)
            sc_p = f"/etc/shytokryto/provider_cache_{safe_id}.json"
            if not _nonempty_cache_list(sc_p):
                all_subs_cached = False
                break
        elif not _nonempty_cache_list(cache_file):
            all_subs_cached = False
            break
elif str(d.get("vpnSubUrl") or "").strip().startswith(("http://", "https://")):
    all_subs_cached = _nonempty_cache_list(cache_file)
else:
    all_subs_cached = True

cache_flags = ["--cache", cache_file] + (["--offline-cache"] if all_subs_cached else ["--reuse-recent-cache", "600"])
VPS_SECRET_KEYS = ("serverIp", "serverPort", "visionPort", "xhttpPort", "serverName", "savedCustomSniDomain", "foreignSniDomain", "sniFallbackDomain", "fallbackVisionPort", "uuid", "publicKey", "shortId", "hy2Password", "xhttpPath", "panelPort", "panel3xuiPath", "panel3xuiUsername", "panel3xuiPassword", "selfSniEnabled", "sniFallbackEnabled", "remoteSingBoxUrl", "remoteMihomoUrl", "rulesBaseUrl")
rc_all = 0
rules_src_dir = os.path.join(www_root, "rules")
if os.path.exists(sp):
    for pr in profiles:
        pid = str(pr.get("id") or "").strip()
        tok = str(pr.get("remoteSubToken") or "").strip()
        if not pid or not tok:
            continue
        my_pids.add(pid)
        pf_name = f"{client_instance_id}__{pid}.json" if client_instance_id else f"{pid}.json"
        keep_pf.add(pf_name)
        p_cfg = dict(base_sub_cfg)
        is_vpn_only = str(pr.get("routingMode") or p_cfg.get("routingMode") or "") == "vpn_only"
        if not is_vpn_only:
            for key in ("serverIp", "visionPort", "xhttpPort", "xhttpPath", "fingerprint", "serverName", "uuid", "publicKey", "shortId", "hy2Password"):
                if str(d.get(key) or "").strip():
                    p_cfg[key] = d[key]
            if "savedCustomSniDomain" in d:
                p_cfg["savedCustomSniDomain"] = d["savedCustomSniDomain"]
        for key in ("vpnSubUrl", "subscriptions", "subUrlsById", "vpsCountryCode", "secondaryCountryCode", "selfSniEnabled", "foreignSniDomain", "sniFallbackEnabled", "sniFallbackDomain", "fallbackVisionPort"):
            if key in d:
                p_cfg[key] = d[key]
        for key in ("routingMode", "enabledSubscriptionIds", "enabledDirections", "forbidDirectByDirection", "autoFallback", "vpnFallbackToVps", "strictVpsIpLock", "lanBypass", "defaults", "games", "rules"):
            if key in pr:
                p_cfg[key] = pr[key]
        if str(p_cfg.get("routingMode") or "") == "vpn_only":
            for sk in VPS_SECRET_KEYS:
                p_cfg.pop(sk, None)
        p_cfg["subToken"] = tok
        p_cfg["remoteSubToken"] = tok
        if str(pr.get("name") or "").strip():
            p_cfg["profileName"] = str(pr.get("name") or "").strip()
        if client_instance_id:
            p_cfg["clientInstanceId"] = client_instance_id
        sub_out_dir = os.path.join(www_root, f"sub-{tok}")
        os.makedirs(sub_out_dir, exist_ok=True)
        os.chmod(sub_out_dir, 0o755)
        if os.path.isdir(rules_src_dir):
            tok_rules_dir = os.path.join(sub_out_dir, "rules")
            os.makedirs(tok_rules_dir, exist_ok=True)
            os.chmod(tok_rules_dir, 0o755)
            for rf in glob.glob(os.path.join(rules_src_dir, "*")):
                if os.path.isfile(rf) and rf.endswith((".srs", ".mrs", ".yaml")):
                    dst_rf = os.path.join(tok_rules_dir, os.path.basename(rf))
                    try:
                        if os.path.exists(dst_rf): os.unlink(dst_rf)
                        os.link(rf, dst_rf)
                    except Exception:
                        shutil.copy2(rf, dst_rf)
                    try: os.chmod(dst_rf, 0o644)
                    except Exception: pass
        p_cfg["outputPath"] = os.path.join(sub_out_dir, "sing-box.json")
        p_cfg["outputMihomoPath"] = os.path.join(sub_out_dir, "mihomo.yaml")
        pf_path = os.path.join(prof_dir, pf_name)
        open(pf_path + ".tmp", "w", encoding="utf-8").write(json.dumps(p_cfg, ensure_ascii=False, indent=2))
        os.chmod(pf_path + ".tmp", 0o600)
        os.replace(pf_path + ".tmp", pf_path)
        p = subprocess.run(["/usr/bin/python3", sp, "--config", pf_path, *cache_flags, "--mobile"], capture_output=True)
        if p.returncode != 0:
            rc_all = p.returncode
    for old_f in glob.glob(os.path.join(prof_dir, "*.json")):
        bn = os.path.basename(old_f)
        if bn in keep_pf:
            continue
        if client_instance_id:
            if bn.startswith(f"{client_instance_id}__"):
                try: os.unlink(old_f)
                except Exception: pass
            elif "__" not in bn and bn[:-5] in my_pids:
                try: os.unlink(old_f)
                except Exception: pass
        else:
            try: os.unlink(old_f)
            except Exception: pass
    surviving_tokens = set(active_tokens)
    base_tok = str(base_sub_cfg.get("subToken") or "").strip()
    if base_tok:
        surviving_tokens.add(base_tok)
        leg_dir = os.path.join(www_root, f"sub-{base_tok}")
        if os.path.isdir(rules_src_dir) and os.path.isdir(leg_dir):
            leg_rules_dir = os.path.join(leg_dir, "rules")
            os.makedirs(leg_rules_dir, exist_ok=True)
            os.chmod(leg_rules_dir, 0o755)
            for rf in glob.glob(os.path.join(rules_src_dir, "*")):
                if os.path.isfile(rf) and rf.endswith((".srs", ".mrs", ".yaml")):
                    dst_rf = os.path.join(leg_rules_dir, os.path.basename(rf))
                    try:
                        if os.path.exists(dst_rf): os.unlink(dst_rf)
                        os.link(rf, dst_rf)
                    except Exception:
                        shutil.copy2(rf, dst_rf)
                    try: os.chmod(dst_rf, 0o644)
                    except Exception: pass
        subprocess.run(["/usr/bin/python3", sp, "--config", "/etc/shytokryto/subgen.json", *cache_flags, "--mobile"], capture_output=True)
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        try:
            pf_obj = json.load(open(pf, encoding="utf-8"))
            t_pf = str(pf_obj.get("subToken") or "").strip()
            if t_pf:
                surviving_tokens.add(t_pf)
        except Exception:
            pass
    if os.path.isdir(www_root):
        for sub_dir in glob.glob(os.path.join(www_root, "sub-*")):
            bn = os.path.basename(sub_dir)
            tok = bn[4:] if bn.startswith("sub-") else ""
            if tok and tok not in surviving_tokens:
                shutil.rmtree(sub_dir, ignore_errors=True)
sys.exit(rc_all)
"""


def parse_ver(s: str) -> list[int]:
    """Parse dotted semantic version numbers from version strings."""
    m = re.search(r"(\d+\.\d+(?:\.\d+)?)", s or "")
    return [int(x) for x in m.group(1).split(".")] if m else []


def is_newer(inst_s: str, lat_s: str) -> bool:
    """Return True if semantic version `lat_s` is strictly newer than `inst_s`."""
    a, b = parse_ver(inst_s), parse_ver(lat_s)
    if not a or not b:
        return False
    for i in range(max(len(a), len(b))):
        av = a[i] if i < len(a) else 0
        bv = b[i] if i < len(b) else 0
        if bv != av:
            return bv > av
    return False
