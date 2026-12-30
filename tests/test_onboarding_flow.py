#!/usr/bin/env python3
"""End-to-end sandboxed onboarding, SSH alias, docs, UI navigation, and service discovery tests."""

from __future__ import annotations

import http.server
import json
import os
import pathlib
import shutil
import stat
import subprocess
import sys
import tempfile
import threading

from _helpers import (
    CLI_SRC,
    DUMMY_HY2,
    DUMMY_PUB,
    DUMMY_UUID,
    ROOT,
    SETUP_VPS_SRC,
    find_mihomo,
    find_singbox,
    run_mihomo_check,
    run_singbox_check,
)


def _run_cli(args: list[str], env: dict[str, str]) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(CLI_SRC), *args],
        env=env,
        capture_output=True,
        text=True,
        timeout=30,
    )


def _seed_mock_cache(support_dir: pathlib.Path) -> None:
    support_dir.mkdir(parents=True, exist_ok=True)
    nodes = [
        {
            "name": "🇩🇪 Германия · Франкфурт",
            "type": "vless",
            "server": "198.51.100.11",
            "port": 443,
            "uuid": DUMMY_UUID,
            "tls": True,
            "network": "tcp",
            "flow": "xtls-rprx-vision",
            "reality-opts": {"public-key": DUMMY_PUB, "short-id": "abcd1234"},
        },
        {
            "name": "🇷🇺 Россия · Москва",
            "type": "vless",
            "server": "198.51.100.12",
            "port": 443,
            "uuid": DUMMY_UUID,
            "tls": True,
            "network": "tcp",
        },
    ]
    (support_dir / "provider_cache.json").write_text(json.dumps(nodes, ensure_ascii=False), encoding="utf-8")


def _create_mock_ssh_bin(bin_dir: pathlib.Path, ssh_log: pathlib.Path, server_ip: str = "203.0.113.10") -> None:
    bin_dir.mkdir(parents=True, exist_ok=True)
    mock_ssh = bin_dir / "ssh"
    export_payload = json.dumps(
        {
            "serverIp": server_ip,
            "visionPort": "443",
            "xhttpPort": "8443",
            "panelPort": "33489",
            "serverName": "edge.example.com",
            "vpsCountryCode": "DE",
            "xhttpPath": "/api/v2/stream",
            "fingerprint": "chrome",
            "uuid": DUMMY_UUID,
            "publicKey": DUMMY_PUB,
            "shortId": "abcd1234",
            "hy2Password": DUMMY_HY2,
            "panel3xuiPath": "panel-demo",
            "panel3xuiUsername": "adm-demo",
            "panel3xuiPassword": "DemoPanelPassword123",
            "remoteSingBoxUrl": f"https://edge.example.com/sub-{'a' * 32}/sing-box.json",
        },
        separators=(",", ":"),
    )
    script = (
        f"#!{sys.executable}\n"
        "import json, pathlib, sys\n"
        f"log_p = pathlib.Path({str(ssh_log)!r})\n"
        "with log_p.open('a', encoding='utf-8') as fh:\n"
        "    fh.write(' '.join(sys.argv[1:]) + '\\n')\n"
        "stdin_data = sys.stdin.read()\n"
        "if stdin_data.strip():\n"
        "    print(json.dumps({'ok': True, 'synced': True}))\n"
        "else:\n"
        f"    print({export_payload!r})\n"
        "sys.exit(0)\n"
    )
    mock_ssh.write_text(script, encoding="utf-8")
    os.chmod(mock_ssh, 0o755)


def test_onboarding_vpn_only() -> None:
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    with tempfile.TemporaryDirectory(prefix="shytokryto_ob_vpnon_") as td:
        tp = pathlib.Path(td)
        home_d = tp / "home"
        home_d.mkdir(parents=True)
        (home_d / ".ssh").mkdir()
        (home_d / ".claude.json").write_text("{}", encoding="utf-8")
        (home_d / ".cursor").mkdir()
        (home_d / ".codex").mkdir()
        (home_d / ".codex" / "config.toml").write_text("", encoding="utf-8")

        env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=td, HOME=str(home_d), SHYTOKRYTO_LANG="en")
        _seed_mock_cache(tp / "support")

        assert _run_cli(["migrate", "--json"], env).returncode == 0
        assert _run_cli(["sub", "add", "https://sub-a.example.com/feed", "--name", "SubA", "--json"], env).returncode == 0
        assert _run_cli(["sub", "add", "https://sub-b.example.com/feed", "--name", "SubB", "--json"], env).returncode == 0

        cfg_raw = (tp / "support" / "config_state.json").read_text(encoding="utf-8")
        rt_obj = json.loads((tp / "support" / "secrets_runtime.json").read_text(encoding="utf-8"))
        assert "sub-a.example.com" not in cfg_raw and "sub-b.example.com" not in cfg_raw
        assert "https://sub-a.example.com/feed" in rt_obj.get("subUrlsById", {}).values()

        for args in (
            ["set", "mode", "vpn_only"],
            ["set", "directions", "ru,by"],
            ["set", "forbid-direct-ru", "on"],
            ["set", "forbid-direct-by", "on"],
            ["rules", "sync", "--offline", "--json"],
            ["apply"],
            ["browser", "list", "--json"],
            ["mcp", "connect", "claude-code", "--json"],
            ["mcp", "connect", "grok-build", "--json"],
            ["mcp", "connect", "codex", "--json"],
            ["ui", "open", "setup", "--json"],
        ):
            r = _run_cli(args, env)
            assert r.returncode == 0, f"vpn_only onboarding step {args} failed:\n{r.stdout}\n{r.stderr}"

        mh_txt = (tp / "support" / "mihomo.yaml").read_text(encoding="utf-8")
        sb_txt = (tp / "support" / "sing-box.json").read_text(encoding="utf-8")
        assert "203.0.113.10" not in mh_txt and "203.0.113.10" not in sb_txt
        if mh_bin:
            rc_m, err_m = run_mihomo_check(mh_txt, mh_bin=mh_bin)
            assert rc_m == 0, f"vpn_only mihomo -t failed:\n{err_m}"
        if sb_bin:
            rc_s, err_s = run_singbox_check(json.loads(sb_txt), sb_bin=sb_bin)
            assert rc_s == 0, f"vpn_only sing-box check failed:\n{err_s}"

        r_diag = _run_cli(["diag", "--json"], env)
        assert r_diag.returncode == 0
        d_items = {it["id"]: it for it in json.loads(r_diag.stdout)["items"]}
        assert d_items["cli_mcp"]["status"] == "ok", d_items.get("cli_mcp")


def test_onboarding_dual_and_vps_only_ssh_flow() -> None:
    sb_bin = find_singbox()
    mh_bin = find_mihomo()
    for scenario in ("dual", "vps_only"):
        with tempfile.TemporaryDirectory(prefix=f"shytokryto_ob_{scenario}_") as td:
            tp = pathlib.Path(td)
            home_d = tp / "home"
            ssh_dir = home_d / ".ssh"
            bin_d = tp / "bin"
            ssh_dir.mkdir(parents=True)
            key_p = ssh_dir / "id_ed25519"
            if shutil.which("ssh-keygen"):
                r_kg = subprocess.run(
                    ["ssh-keygen", "-t", "ed25519", "-N", "", "-f", str(key_p), "-q"],
                    capture_output=True,
                    text=True,
                    timeout=10,
                )
                assert r_kg.returncode == 0, r_kg.stderr
            else:
                key_p.write_text("-----BEGIN " + "OPENSSH PRIVATE KEY-----\ndummy\n-----END OPENSSH PRIVATE KEY-----\n", encoding="utf-8")
            os.chmod(key_p, 0o600)

            ssh_log = tp / "ssh_calls.log"
            _create_mock_ssh_bin(bin_d, ssh_log)

            env = dict(
                os.environ,
                SHYTOKRYTO_SANDBOX_DIR=td,
                HOME=str(home_d),
                SHYTOKRYTO_LANG="en",
                PATH=f"{bin_d}:{os.environ.get('PATH', '')}",
            )
            _seed_mock_cache(tp / "support")
            assert _run_cli(["migrate", "--json"], env).returncode == 0

            if scenario == "dual":
                assert _run_cli(["sub", "add", "https://sub-dual.example.com/feed", "--name", "DualSub", "--json"], env).returncode == 0

            r_vps = _run_cli(["vps", "set", "root@203.0.113.10:2222", "--key", str(key_p), "--json"], env)
            assert r_vps.returncode == 0, f"{scenario} vps set failed:\n{r_vps.stdout}\n{r_vps.stderr}"
            vps_out = json.loads(r_vps.stdout)
            assert vps_out["ok"] is True
            assert vps_out["country"] == "DE"
            assert vps_out["sshTarget"] == "vps-de"
            assert vps_out["mode"] == scenario, vps_out

            log_txt = ssh_log.read_text(encoding="utf-8")
            assert "-p 2222" in log_txt
            assert "IdentityAgent=none" in log_txt
            assert "IdentitiesOnly=yes" in log_txt
            assert "root@203.0.113.10" in log_txt

            ssh_cfg_p = ssh_dir / "config"
            assert ssh_cfg_p.exists()
            assert stat.S_IMODE(ssh_cfg_p.stat().st_mode) == 0o600
            ssh_cfg_txt = ssh_cfg_p.read_text(encoding="utf-8")
            assert "Host vps-de" in ssh_cfg_txt
            assert "HostName 203.0.113.10" in ssh_cfg_txt
            assert "Port 2222" in ssh_cfg_txt
            assert "IdentityAgent none" in ssh_cfg_txt
            assert "IdentitiesOnly yes" in ssh_cfg_txt
            assert "IdentityFile " in ssh_cfg_txt

            cfg_txt = (tp / "support" / "config_state.json").read_text(encoding="utf-8")
            rt_obj = json.loads((tp / "support" / "secrets_runtime.json").read_text(encoding="utf-8"))
            assert DUMMY_UUID not in cfg_txt and DUMMY_PUB not in cfg_txt and DUMMY_HY2 not in cfg_txt
            assert "DemoPanelPassword123" not in cfg_txt
            assert rt_obj.get("uuid") == DUMMY_UUID
            assert rt_obj.get("hy2Password") == DUMMY_HY2

            assert _run_cli(["apply"], env).returncode == 0
            mh_txt = (tp / "support" / "mihomo.yaml").read_text(encoding="utf-8")
            sb_txt = (tp / "support" / "sing-box.json").read_text(encoding="utf-8")
            if mh_bin:
                rc_m, err_m = run_mihomo_check(mh_txt, mh_bin=mh_bin)
                assert rc_m == 0, f"{scenario} mihomo -t failed:\n{err_m}"
            if sb_bin:
                rc_s, err_s = run_singbox_check(json.loads(sb_txt), sb_bin=sb_bin)
                assert rc_s == 0, f"{scenario} sing-box check failed:\n{err_s}"


def test_docs_ui_and_discover_cli_and_mcp() -> None:
    class _MockClashHandler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):  # noqa: N802
            if self.path == "/connections":
                body = json.dumps({
                    "connections": [
                        {
                            "rule": "Match",
                            "chains": ["VPN Авто → VPS", "🌍 Мир"],
                            "metadata": {
                                "host": "api.openai.com",
                                "destinationIP": "198.51.100.40",
                                "destinationPort": "443",
                                "network": "tcp",
                                "process": "ChatGPT",
                            },
                        },
                        {
                            "rule": "Match",
                            "chains": ["VPN Авто → VPS", "🌍 Мир"],
                            "metadata": {
                                "host": "d123.cloudfront.net",
                                "destinationIP": "198.51.100.41",
                                "destinationPort": "443",
                                "network": "tcp",
                                "process": "DemoApp",
                            },
                        },
                        {
                            "rule": "Match",
                            "chains": ["DIRECT"],
                            "metadata": {
                                "host": "sub.private-panel.example.net",
                                "destinationIP": "203.0.113.10",
                                "destinationPort": "443",
                                "network": "tcp",
                                "process": "mihomo",
                            },
                        },
                    ]
                }).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
            else:
                self.send_response(404)
                self.end_headers()

        def log_message(self, format, *args):  # noqa: A002
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _MockClashHandler)
    srv_thread = threading.Thread(target=srv.serve_forever, daemon=True)
    srv_thread.start()
    try:
        port = srv.server_address[1]
        with tempfile.TemporaryDirectory(prefix="shytokryto_docs_ui_disc_") as td:
            tp = pathlib.Path(td)
            sup = tp / "support"
            sup.mkdir(parents=True)
            (tp / "home").mkdir(parents=True)
            env = dict(
                os.environ,
                SHYTOKRYTO_SANDBOX_DIR=td,
                HOME=str(tp / "home"),
                SHYTOKRYTO_LANG="ru",
                SHYTOKRYTO_CLASH_API_URL=f"http://127.0.0.1:{port}",
            )
            assert _run_cli(["set", "directions", "ru"], env).returncode == 0
            assert _run_cli(["migrate", "--json"], env).returncode == 0
            # Seed private server IP & subscription domain to test redaction in discover connections
            cfg_p = sup / "config_state.json"
            st = json.loads(cfg_p.read_text(encoding="utf-8")) if cfg_p.exists() else {}
            st["serverIp"] = "203.0.113.10"
            cfg_p.write_text(json.dumps(st), encoding="utf-8")
            rt_p = sup / "secrets_runtime.json"
            rt = json.loads(rt_p.read_text(encoding="utf-8")) if rt_p.exists() else {}
            rt["vpnSubUrl"] = "https://sub.private-panel.example.net/feed"
            rt_p.write_text(json.dumps(rt), encoding="utf-8")

            # Status includes sandbox-safe thirdPartyVpn field
            r_st = _run_cli(["status", "--no-ip", "--json"], env)
            assert r_st.returncode == 0
            st_obj = json.loads(r_st.stdout)
            assert isinstance(st_obj.get("thirdPartyVpn"), dict) and st_obj["thirdPartyVpn"].get("detected") is False

            # Docs CLI checks (RU + EN + traversal block)
            r_dl_ru = _run_cli(["docs", "list", "--json"], env)
            assert r_dl_ru.returncode == 0 and len(json.loads(r_dl_ru.stdout)["guides"]) == 13
            r_dl_en = _run_cli(["--lang", "en", "docs", "list", "--json"], env)
            assert r_dl_en.returncode == 0 and len(json.loads(r_dl_en.stdout)["guides"]) == 13
            r_dr = _run_cli(["docs", "read", "11", "--json"], env)
            assert r_dr.returncode == 0
            r_dr_obj = json.loads(r_dr.stdout)
            assert "LibertyVPN" in r_dr_obj["content"] and "BlancVPN" in r_dr_obj["content"]
            r_dr_en = _run_cli(["--lang", "en", "docs", "read", "11-vpn-providers.md", "--json"], env)
            assert r_dr_en.returncode == 0 and "LibertyVPN" in json.loads(r_dr_en.stdout)["content"]
            r_d12_ru = _run_cli(["docs", "read", "12", "--json"], env)
            assert r_d12_ru.returncode == 0 and "discover" in json.loads(r_d12_ru.stdout)["content"]
            r_d12_en = _run_cli(["--lang", "en", "docs", "read", "12-cli-mcp.md", "--json"], env)
            assert r_d12_en.returncode == 0 and "Qwen Code" in json.loads(r_d12_en.stdout)["content"]
            r_ds = _run_cli(["docs", "search", "BlancVPN", "--json"], env)
            assert r_ds.returncode == 0 and len(json.loads(r_ds.stdout)["hits"]) >= 1
            assert _run_cli(["docs", "read", "../AGENTS.md", "--json"], env).returncode != 0

            # UI CLI checks
            (sup / "ui_state.json").write_text(
                json.dumps({
                    "appRunning": True,
                    "windowVisible": True,
                    "section": "browsers",
                    "sectionTitleRu": "Браузеры",
                    "sectionTitleEn": "Browsers",
                    "selectedProfileName": "Основной",
                }),
                encoding="utf-8",
            )
            r_us = _run_cli(["ui", "state", "--json"], env)
            assert r_us.returncode == 0 and json.loads(r_us.stdout)["section"] == "browsers"
            r_uo = _run_cli(["ui", "open", "setup", "--doc", "11", "--rules-tab", "games", "--json"], env)
            assert r_uo.returncode == 0
            nav_req = json.loads((sup / "ui_nav_request.json").read_text(encoding="utf-8"))
            assert nav_req["section"] == "setup" and nav_req["docsPage"] == "11" and nav_req["rulesTab"] == "games"

            # Discover CLI checks
            r_lk = _run_cli(["discover", "lookup", "steam", "--offline", "--json"], env)
            assert r_lk.returncode == 0
            lk_obj = json.loads(r_lk.stdout)
            assert "steampowered.com" in lk_obj["domainSuffix"]
            r_sr = _run_cli(["discover", "search", "riot", "--offline", "--json"], env)
            assert r_sr.returncode == 0 and any("riot" in str(m.get("slug", "")).lower() for m in json.loads(r_sr.stdout)["matches"])
            r_cn = _run_cli(["discover", "connections", "--json"], env)
            assert r_cn.returncode == 0, r_cn.stderr
            cn_obj = json.loads(r_cn.stdout)
            assert "openai.com" in cn_obj["suggestedRootDomains"]
            assert "cloudfront.net" not in cn_obj["suggestedRootDomains"]
            assert "203.0.113.10" not in json.dumps(cn_obj)
            assert "sub.private-panel.example.net" not in json.dumps(cn_obj)
            assert "ChatGPT" in cn_obj["processes"]

            # MCP stdio checks for shytokryto_docs, shytokryto_app_ui, shytokryto_discover
            proc = subprocess.Popen(
                [sys.executable, str(CLI_SRC), "mcp"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=env,
            )
            try:
                assert proc.stdin is not None and proc.stdout is not None
                for payload in (
                    {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05", "capabilities": {}}},
                    {"jsonrpc": "2.0", "id": 2, "method": "tools/call", "params": {"name": "shytokryto_docs", "arguments": {"action": "read", "page": "11", "lang": "ru"}}},
                    {"jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": {"name": "shytokryto_app_ui", "arguments": {"action": "state"}}},
                    {"jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": {"name": "shytokryto_app_ui", "arguments": {"action": "open", "section": "setup"}}},
                    {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "shytokryto_discover", "arguments": {"action": "connections"}}},
                ):
                    proc.stdin.write((json.dumps(payload) + "\n").encode("utf-8"))
                proc.stdin.flush()
                proc.stdin.close()
                lines = [json.loads(ln.decode("utf-8")) for ln in proc.stdout.readlines() if ln.strip()]
                assert proc.wait(timeout=15) == 0
                by_id = {r["id"]: r for r in lines}
                assert "BlancVPN" in by_id[2]["result"]["content"][0]["text"]
                assert json.loads(by_id[3]["result"]["content"][0]["text"])["section"] == "browsers"
                assert json.loads(by_id[4]["result"]["content"][0]["text"])["requested"]["section"] == "setup"
                disc_res = json.loads(by_id[5]["result"]["content"][0]["text"])
                assert "openai.com" in disc_res["suggestedRootDomains"]
                assert "203.0.113.10" not in json.dumps(disc_res)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=5)
    finally:
        srv.shutdown()
        srv.server_close()


def test_onboarding_docs_and_setup_script_contracts() -> None:
    agents_txt = (ROOT / "AGENTS.md").read_text(encoding="utf-8")
    for tok in (
        "## 0.",
        "ssh-keygen",
        "ssh-copy-id",
        "vps set",
        "mcp connect",
        "ui open setup",
        "shytokryto_docs",
        "shytokryto_app_ui",
        "shytokryto_discover",
    ):
        assert tok in agents_txt, f"AGENTS.md missing Section 0 contract token: {tok}"
    r_hlp = subprocess.run(["bash", str(SETUP_VPS_SRC), "--help"], capture_output=True, text=True, timeout=10)
    assert r_hlp.returncode == 0
    assert "--domain" in r_hlp.stdout and "--ssh-port" in r_hlp.stdout


def run_all() -> bool:
    test_onboarding_vpn_only()
    test_onboarding_dual_and_vps_only_ssh_flow()
    test_docs_ui_and_discover_cli_and_mcp()
    test_onboarding_docs_and_setup_script_contracts()
    print("[OK] Onboarding E2E flows (vpn_only, dual, vps_only), SSH alias, docs, UI, and discover checks passed")
    return True


if __name__ == "__main__":
    sys.exit(0 if run_all() else 1)
