#!/usr/bin/env python3
"""Tests for cli/_common.py, sandboxed cli/shytokryto.py lifecycle, and macOS daemon shell invariants."""

from __future__ import annotations

import hashlib
import json
import os
import pathlib
import subprocess
import sys
import tempfile

from _helpers import CLI_COMMON_SRC, CLI_SRC, DAEMONS_DIR, ROOT


def _run_cli(args: list[str], env: dict[str, str], input_text: str | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(CLI_SRC), *args],
        env=env,
        input=input_text,
        capture_output=True,
        text=True,
        timeout=30,
    )


def test_common_module_and_sandbox_isolation() -> None:
    if str(ROOT / "cli") not in sys.path:
        sys.path.insert(0, str(ROOT / "cli"))
    import _common

    users_root = "/" + "Users"
    assert _common.normalize_portable_ssh_key_path(f"{users_root}/alice/.ssh/id_ed25519") == "~/.ssh/id_ed25519"
    assert _common.normalize_portable_ssh_key_path(f"{users_root}/bob") == "~"
    assert _common.normalize_portable_ssh_key_path("/etc/ssh/custom_key") == "/etc/ssh/custom_key"
    assert _common.normalize_portable_ssh_key_path("") == ""

    with tempfile.TemporaryDirectory(prefix="shytokryto_common_test_") as td:
        tp = pathlib.Path(td)
        target = tp / "state.json"
        _common.atomic_write_json(target, {"ok": True, "count": 42}, mode=0o600)
        assert json.loads(target.read_text(encoding="utf-8")) == {"ok": True, "count": 42}
        assert (target.stat().st_mode & 0o777) == 0o600

        # Subprocess with HOME overridden (even without SHYTOKRYTO_SANDBOX_DIR) must isolate CTL_DIR
        sub_env = dict(os.environ, HOME=str(tp / "fake_home"))
        sub_env.pop("SHYTOKRYTO_SANDBOX_DIR", None)
        probe = subprocess.run(
            [
                sys.executable,
                "-c",
                "import pathlib, sys; sys.path.insert(0, 'cli'); import _common; "
                "assert str(_common.CTL_DIR).startswith(pathlib.Path.home().as_posix()); "
                "assert '/var/db/' not in str(_common.CTL_DIR); "
                "assert _common._IS_SANDBOXED is True",
            ],
            cwd=str(ROOT),
            env=sub_env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        assert probe.returncode == 0, f"HOME sandbox isolation failed:\n{probe.stderr}"
    assert CLI_COMMON_SRC.exists()


def test_sandboxed_cli_lifecycle() -> None:
    with tempfile.TemporaryDirectory(prefix="shytokryto_cli_sb_") as td:
        tp = pathlib.Path(td)
        env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=td, HOME=str(tp / "home"), SHYTOKRYTO_LANG="en")
        (tp / "home" / ".ssh").mkdir(parents=True)

        # Seed initial valid config_state.json in sandbox
        r_mig = _run_cli(["migrate", "--json"], env)
        assert r_mig.returncode == 0, f"migrate --json failed: {r_mig.stderr}"

        # Profiles: create, list, rename, use, subs, delete
        r_pcreate = _run_cli(["profile", "create", "Alpha", "--mode", "vpn_only", "--use", "--json"], env)
        assert r_pcreate.returncode == 0, f"profile create failed: {r_pcreate.stdout}{r_pcreate.stderr}"
        assert _run_cli(["profile", "rename", "Alpha", "AlphaTwo", "--json"], env).returncode == 0
        r_plist = _run_cli(["profile", "list", "--json"], env)
        assert r_plist.returncode == 0 and "AlphaTwo" in r_plist.stdout

        # Subscriptions: add, list, profile subs list/set, disable, enable, remove
        assert _run_cli(["sub", "add", "https://sub-one.example.com/feed", "--name", "SubOne", "--json"], env).returncode == 0
        assert _run_cli(["sub", "add", "https://sub-two.example.com/feed", "--name", "SubTwo", "--json"], env).returncode == 0
        r_psubs = _run_cli(["profile", "subs", "set", "SubOne", "--json"], env)
        assert r_psubs.returncode == 0 and json.loads(r_psubs.stdout).get("allLinked") is False, r_psubs.stdout
        r_psubs_all = _run_cli(["profile", "subs", "set", "all", "--json"], env)
        assert r_psubs_all.returncode == 0 and json.loads(r_psubs_all.stdout).get("allLinked") is True, r_psubs_all.stdout
        r_slist = _run_cli(["sub", "list", "--json"], env)
        assert r_slist.returncode == 0 and "SubOne" in r_slist.stdout
        assert _run_cli(["sub", "disable", "SubOne", "--json"], env).returncode == 0
        assert _run_cli(["sub", "enable", "SubOne", "--json"], env).returncode == 0
        assert _run_cli(["sub", "remove", "SubOne", "--json"], env).returncode == 0
        assert _run_cli(["sub", "remove", "SubTwo", "--json"], env).returncode == 0

        # Custom rules: add, list, disable, enable, remove
        assert _run_cli(["rule", "add", "DOMAIN-SUFFIX", "unit-rule.example.com", "DIRECT", "--note", "unit"], env).returncode == 0
        r_rlist = _run_cli(["rule", "list", "--json"], env)
        assert r_rlist.returncode == 0 and "unit-rule.example.com" in r_rlist.stdout
        assert _run_cli(["rule", "disable", "1"], env).returncode == 0
        assert _run_cli(["rule", "enable", "1"], env).returncode == 0
        assert _run_cli(["rule", "remove", "1"], env).returncode == 0

        # Games: add, list, disable, enable, remove
        assert _run_cli(["game", "add", "UnitGame", "unitgame.example.com"], env).returncode == 0
        r_glist = _run_cli(["game", "list", "--json"], env)
        assert r_glist.returncode == 0 and "UnitGame" in r_glist.stdout
        assert _run_cli(["game", "disable", "UnitGame"], env).returncode == 0
        assert _run_cli(["game", "enable", "UnitGame"], env).returncode == 0
        assert _run_cli(["game", "remove", "UnitGame"], env).returncode == 0

        # Settings get/set including 4-mode menubar-tint-mode, appearance, presence, rules-sync-hours
        assert _run_cli(["set", "always-show-qr", "on", "--json"], env).returncode == 0
        r_get = _run_cli(["get", "always-show-qr", "--json"], env)
        assert r_get.returncode == 0 and json.loads(r_get.stdout).get("always-show-qr") is True, r_get.stdout
        for tval in ("monochrome", "always-colored-full", "monochrome-full", "always-colored"):
            assert _run_cli(["set", "menubar-tint-mode", tval, "--json"], env).returncode == 0
            assert json.loads(_run_cli(["get", "menubar-tint-mode", "--json"], env).stdout)["menubar-tint-mode"] == tval
        assert _run_cli(["set", "appearance", "dark", "--json"], env).returncode == 0
        assert json.loads(_run_cli(["get", "appearance", "--json"], env).stdout)["appearance"] == "dark"
        assert _run_cli(["set", "presence", "both", "--json"], env).returncode == 0
        assert json.loads(_run_cli(["get", "presence", "--json"], env).stdout)["presence"] == "both"
        assert _run_cli(["set", "rules-sync-hours", "12", "--json"], env).returncode == 0
        assert json.loads(_run_cli(["get", "rules-sync-hours", "--json"], env).stdout)["rules-sync-hours"] == 12
        assert _run_cli(["set", "always-show-qr", "off", "--json"], env).returncode == 0
        assert _run_cli(["set", "auto-generate-profile-name", "off", "--json"], env).returncode == 0

        # Sandboxed ks / browser / cli_mcp diag & MCP client wiring (zero host mutation)
        assert _run_cli(["ks", "on"], env).returncode == 0
        assert (tp / "ctl" / "desired.json").exists()
        r_br = _run_cli(["browser", "list", "--json"], env)
        assert r_br.returncode == 0 and json.loads(r_br.stdout).get("sandboxed") is True

        claude_cfg = tp / "home" / ".claude.json"
        claude_cfg.write_text(json.dumps({"mcpServers": {"other": {"command": "other"}}}), encoding="utf-8")
        os.chmod(claude_cfg, 0o600)
        codex_cfg = tp / "home" / ".codex" / "config.toml"
        codex_cfg.parent.mkdir(parents=True, exist_ok=True)
        codex_cfg.write_text(
            '[mcp_servers.other]\ncommand = "other"\n\n'
            '[mcp_servers.shytokryto]\ncommand = "old"\n\n'
            '[mcp_servers.shytokryto.env]\nFOO = "bar"\n',
            encoding="utf-8",
        )
        os.chmod(codex_cfg, 0o600)

        assert _run_cli(["diag", "--fix", "fix_cli_mcp", "--json"], env).returncode == 0
        # Installed POSIX wrapper must execute directly (including stripped GUI PATH) with all sibling modules copied
        launcher_bin = tp / "home" / ".local" / "bin" / "shytokryto"
        assert launcher_bin.is_file() and not launcher_bin.is_symlink() and os.access(launcher_bin, os.X_OK)
        r_launch = subprocess.run([str(launcher_bin), "status", "--no-ip", "--json"], env=env, capture_output=True, text=True, timeout=20)
        assert r_launch.returncode == 0 and "vpn" in json.loads(r_launch.stdout), r_launch.stderr
        gui_env = dict(env)
        gui_env["PATH"] = "/usr/bin:/bin"
        r_launch_gui = subprocess.run([str(launcher_bin), "status", "--no-ip", "--json"], env=gui_env, capture_output=True, text=True, timeout=20)
        assert r_launch_gui.returncode == 0 and "vpn" in json.loads(r_launch_gui.stdout), r_launch_gui.stderr
        assert r_launch.returncode == 0 and "vpn" in json.loads(r_launch.stdout), r_launch.stderr

        r_mc = _run_cli(["mcp", "clients", "--json"], env)
        assert r_mc.returncode == 0
        mc_clients = {c["id"]: c for c in json.loads(r_mc.stdout)["clients"]}
        assert list(mc_clients.keys()) == [
            "claude-desktop", "claude-code", "grok-build", "antigravity", "codex", "qwen-code"
        ], mc_clients
        assert mc_clients["grok-build"]["name"] == "Grok Build"
        assert mc_clients["grok-build"]["configPath"].endswith("/.cursor/mcp.json")
        assert mc_clients["antigravity"]["configPath"].endswith("/.gemini/config/mcp_config.json")
        assert mc_clients["qwen-code"]["configPath"].endswith("/.qwen/settings.json")
        assert "windsurf" not in mc_clients and "gemini-cli" not in mc_clients

        legacy_agy_cfg = tp / "home" / ".gemini" / "antigravity" / "mcp_config.json"
        legacy_agy_cfg.parent.mkdir(parents=True, exist_ok=True)
        legacy_agy_cfg.write_text(
            json.dumps({"mcpServers": {"shytokryto": {"command": "old"}, "keepMe": {"command": "k"}}}),
            encoding="utf-8",
        )
        agy_cfg = tp / "home" / ".gemini" / "config" / "mcp_config.json"
        agy_cfg.parent.mkdir(parents=True, exist_ok=True)
        agy_cfg.write_text(json.dumps({"mcpServers": {"other": {"command": "a-other"}}}), encoding="utf-8")
        qwen_cfg = tp / "home" / ".qwen" / "settings.json"
        qwen_cfg.parent.mkdir(parents=True, exist_ok=True)
        qwen_cfg.write_text(json.dumps({"mcpServers": {"other": {"command": "q-other"}}}), encoding="utf-8")

        assert _run_cli(["mcp", "connect", "claude-code", "--json"], env).returncode == 0
        assert _run_cli(["mcp", "connect", "codex", "--json"], env).returncode == 0
        assert _run_cli(["mcp", "connect", "grok-build", "--json"], env).returncode == 0
        for alias_name in ("agy", "gemini", "gemini-cli", "antigravity"):
            r_al = _run_cli(["mcp", "connect", alias_name, "--json"], env)
            assert r_al.returncode == 0, f"Alias {alias_name} failed: {r_al.stdout}{r_al.stderr}"
            al_clients = {c["id"]: c for c in json.loads(r_al.stdout)["clients"]}
            assert al_clients["antigravity"]["connected"] is True
            assert al_clients["antigravity"]["configPath"].endswith("/.gemini/config/mcp_config.json")
        assert _run_cli(["mcp", "connect", "qwen-code", "--json"], env).returncode == 0
        assert (tp / "home" / ".cursor" / "mcp.json").exists()
        assert (claude_cfg.stat().st_mode & 0o777) == 0o600
        assert (codex_cfg.stat().st_mode & 0o777) == 0o600
        assert "other" in json.loads(claude_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "shytokryto" in json.loads(claude_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "other" in json.loads(agy_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "shytokryto" in json.loads(agy_cfg.read_text(encoding="utf-8"))["mcpServers"]
        legacy_parsed = json.loads(legacy_agy_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "shytokryto" not in legacy_parsed and "keepMe" in legacy_parsed
        assert "other" in json.loads(qwen_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "shytokryto" in json.loads(qwen_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "[mcp_servers.other]" in codex_cfg.read_text(encoding="utf-8")
        assert "[mcp_servers.shytokryto]" in codex_cfg.read_text(encoding="utf-8")
        r_d = _run_cli(["diag", "--json"], env)
        assert r_d.returncode == 0
        d_items = {it["id"]: it for it in json.loads(r_d.stdout)["items"]}
        assert d_items["cli_mcp"]["status"] == "ok" and "Claude Code" in d_items["cli_mcp"]["detail"]
        r_disc_all = _run_cli(["mcp", "disconnect", "all", "--json"], env)
        assert r_disc_all.returncode == 0, r_disc_all.stdout + r_disc_all.stderr
        assert "shytokryto" not in json.loads(claude_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "shytokryto" not in json.loads(agy_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "other" in json.loads(agy_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "shytokryto" not in json.loads(qwen_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "other" in json.loads(qwen_cfg.read_text(encoding="utf-8"))["mcpServers"]
        assert "[mcp_servers.shytokryto]" not in codex_cfg.read_text(encoding="utf-8")
        assert "[mcp_servers.shytokryto.env]" not in codex_cfg.read_text(encoding="utf-8")
        assert "shytokryto" not in json.loads((tp / "home" / ".cursor" / "mcp.json").read_text(encoding="utf-8"))["mcpServers"]

        # Switch back & delete AlphaTwo
        r_plist2 = _run_cli(["profile", "list", "--json"], env)
        profs = json.loads(r_plist2.stdout)["profiles"]
        first_name = [p["name"] for p in profs if p["name"] != "AlphaTwo"][0]
        assert _run_cli(["profile", "use", first_name, "--json"], env).returncode == 0
        assert _run_cli(["profile", "delete", "AlphaTwo", "--json"], env).returncode == 0

        # Plaintext backup export/import round-trip (B7 already tests encrypted AES-256-GCM)
        bk_plain = tp / "backup_plain.json"
        r_bexp = _run_cli(["backup", "export", str(bk_plain)], env)
        assert r_bexp.returncode == 0 and bk_plain.exists()
        assert _run_cli(["backup", "import", str(bk_plain)], env).returncode == 0

        # Directions getter, padded docs navigation, sandbox status/defaults isolation, third-party VPN helper
        r_dirs = _run_cli(["get", "directions", "--json"], env)
        assert r_dirs.returncode == 0 and isinstance(json.loads(r_dirs.stdout).get("directions"), list), r_dirs.stdout

        r_ui_doc = _run_cli(["ui", "open", "docs", "--doc", "3", "--json"], env)
        assert r_ui_doc.returncode == 0, f"ui open docs failed: {r_ui_doc.stdout}{r_ui_doc.stderr}"
        nav_req = json.loads((tp / "support" / "ui_nav_request.json").read_text(encoding="utf-8"))
        assert nav_req.get("docsPage") == "03" and nav_req.get("section") == "docs", nav_req

        r_stat = _run_cli(["status", "--no-ip", "--json"], env)
        assert r_stat.returncode == 0 and "vpn" in json.loads(r_stat.stdout), r_stat.stdout

        # Bilingual --help & positional-flexible --lang ru|en coverage
        env_ru = dict(env, SHYTOKRYTO_LANG="ru")
        r_help_ru = _run_cli(["--help"], env_ru)
        assert r_help_ru.returncode == 0 and "Единый CLI для управления shytokryto" in r_help_ru.stdout, r_help_ru.stderr
        r_help_ru_flag = _run_cli(["--lang", "ru", "--help"], env)
        assert r_help_ru_flag.returncode == 0 and "Единый CLI для управления shytokryto" in r_help_ru_flag.stdout, r_help_ru_flag.stderr
        r_help_en = _run_cli(["--lang", "en", "--help"], env_ru)
        assert r_help_en.returncode == 0 and "Unified CLI for shytokryto" in r_help_en.stdout, r_help_en.stderr
        r_route_en = _run_cli(["route", "--lang", "en", "--help"], env_ru)
        assert r_route_en.returncode == 0 and "List categories, presets and targets" in r_route_en.stdout, r_route_en.stderr
        r_prof_ru = _run_cli(["profile", "--help"], env_ru)
        assert r_prof_ru.returncode == 0 and "Список всех профилей маршрутизации" in r_prof_ru.stdout, r_prof_ru.stderr
        r_prof_en = _run_cli(["profile", "--lang", "en", "--help"], env_ru)
        assert r_prof_en.returncode == 0 and "List all routing profiles" in r_prof_en.stdout, r_prof_en.stderr
        r_br_ru = _run_cli(["browser", "policy", "--lang", "ru", "--help"], env)
        assert r_br_ru.returncode == 0 and "Bundle ID, имя, индекс браузера" in r_br_ru.stdout, r_br_ru.stderr
        r_stat_en = _run_cli(["status", "--no-ip", "--json", "--lang", "en"], env_ru)
        assert r_stat_en.returncode == 0 and "vpn" in json.loads(r_stat_en.stdout), r_stat_en.stderr
        r_docs_override = _run_cli(["--lang", "ru", "docs", "list", "--lang", "en", "--json"], env_ru)
        assert r_docs_override.returncode == 0 and json.loads(r_docs_override.stdout).get("lang") == "en", r_docs_override.stdout
        r_lang_bad = _run_cli(["route", "--lang", "invalid", "--help"], env)
        assert r_lang_bad.returncode != 0, "Expected invalid --lang choice to fail"

        r_sb_probe = subprocess.run(
            [
                sys.executable,
                "-c",
                "import sys; sys.path.insert(0, 'cli'); import _common, shytokryto as cli; "
                "tpv = _common.detect_third_party_vpn(); assert isinstance(tpv, dict) and 'detected' in tpv; "
                "assert cli.read_default_bool('shytokryto.lang', False) is False; "
                "assert cli._clash_api_base() == ''",
            ],
            cwd=str(ROOT),
            env=env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        assert r_sb_probe.returncode == 0, f"Sandbox isolation assertions failed:\n{r_sb_probe.stderr}"


def test_daemon_shell_invariants() -> None:
    cored = (DAEMONS_DIR / "shytokryto-cored.sh").read_text(encoding="utf-8")
    ks = (DAEMONS_DIR / "shytokryto-killswitch.sh").read_text(encoding="utf-8")

    for script_name in ("shytokryto-cored.sh", "shytokryto-killswitch.sh", "install.sh"):
        p = DAEMONS_DIR / script_name
        r_bash = subprocess.run(["bash", "-n", str(p)], capture_output=True, text=True, timeout=10)
        assert r_bash.returncode == 0, f"bash -n failed for {script_name}:\n{r_bash.stderr}"

    assert "ANCHOR=\"com.apple/shytokryto\"" in ks
    assert "pfctl -d" not in ks and "pfctl -d" not in cored, "Must never disable global pf!"
    assert "port { 53, 853 }" in ks, "Kill Switch must block LAN/ULA DNS 53/853"
    assert "flushDnsNonce" in cored, "cored must handle passwordless manual DNS flush"
    assert "clearLogNonce" in cored, "cored must handle passwordless local log truncation"
    assert "umask 077" in cored, "cored must enforce umask 077 for private DB/logs"
    assert "cache.db" in cored, "cored must harden cache.db permissions"
    assert "wakeup.pipe" in cored, "cored must use non-blocking wakeup FIFO"
    assert "desired.lock" in cored and "desired.lock" in ks, "daemons must flock desired.lock"

    setup_vps = (ROOT / "vps" / "setup-vps.sh").read_text(encoding="utf-8")
    assert "Still taking shape." in setup_vps
    assert "Design &amp; engineering" not in setup_vps

    with tempfile.TemporaryDirectory(prefix="shytokryto_drift_sb_") as dtd:
        dtp = pathlib.Path(dtd)
        bdir = dtp / "bundled"
        hdir = dtp / "host"
        bdir.mkdir()
        hdir.mkdir()
        (bdir / "a.sh").write_text("#!/bin/sh\necho __HOME__\n", encoding="utf-8")
        (hdir / "a.sh").write_text(f"#!/bin/sh\necho {pathlib.Path.home()}\n", encoding="utf-8")
        (bdir / "b.sh").write_text("#!/bin/sh\necho v2\n", encoding="utf-8")
        (hdir / "b.sh").write_text("#!/bin/sh\necho v1\n", encoding="utf-8")
        sys.path.insert(0, str(ROOT / "cli"))
        import diag as _diag
        assert _diag._check_daemons_drift(
            bundled_dir=bdir,
            host_files=[("a.sh", hdir / "a.sh"), ("b.sh", hdir / "b.sh")],
        ) == ["b.sh"]


def test_mcp_stdio_server() -> None:
    def _send_jsonl(proc: subprocess.Popen[bytes], obj: dict) -> None:
        assert proc.stdin is not None
        proc.stdin.write((json.dumps(obj, separators=(",", ":")) + "\n").encode("utf-8"))
        proc.stdin.flush()

    def _recv_jsonl(proc: subprocess.Popen[bytes]) -> dict:
        assert proc.stdout is not None
        line = proc.stdout.readline()
        assert line, f"MCP server exited early: stderr={(proc.stderr.read().decode('utf-8', 'ignore') if proc.stderr else '')}"
        return json.loads(line.decode("utf-8"))

    with tempfile.TemporaryDirectory(prefix="shytokryto_mcp_sb_") as td:
        tp = pathlib.Path(td)
        env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=td, HOME=str(tp / "home"), SHYTOKRYTO_LANG="en")
        (tp / "home" / ".ssh").mkdir(parents=True)
        assert _run_cli(["migrate", "--json"], env).returncode == 0

        proc = subprocess.Popen(
            [sys.executable, str(CLI_SRC), "mcp"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
        )
        try:
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2024-11-05", "capabilities": {}}})
            init_resp = _recv_jsonl(proc)
            assert init_resp["id"] == 1
            assert init_resp["result"]["serverInfo"]["name"] == "shytokryto"
            assert "tools" in init_resp["result"]["capabilities"]

            _send_jsonl(proc, {"jsonrpc": "2.0", "method": "notifications/initialized"})
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 2, "method": "ping"})
            ping_resp = _recv_jsonl(proc)
            assert ping_resp == {"jsonrpc": "2.0", "id": 2, "result": {}}

            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 3, "method": "tools/list"})
            list_resp = _recv_jsonl(proc)
            tools = list_resp["result"]["tools"]
            names = {t["name"] for t in tools}
            assert len(tools) == 31, f"Expected 31 MCP tools, got {len(tools)}"
            for expected in (
                "shytokryto_status",
                "shytokryto_diag",
                "shytokryto_diag_fix",
                "shytokryto_fix",
                "shytokryto_profile_create",
                "shytokryto_profile_edit",
                "shytokryto_browser",
                "shytokryto_sub_manage",
                "shytokryto_game_manage",
                "shytokryto_settings_set",
                "shytokryto_vps_sni_fallback",
                "shytokryto_update",
                "shytokryto_docs",
                "shytokryto_app_ui",
                "shytokryto_discover",
            ):
                assert expected in names, f"Missing expected MCP tool {expected}"
            assert not any(
                bad in names
                for bad in ("shytokryto_uninstall", "shytokryto_reset", "shytokryto_backup", "shytokryto_off", "shytokryto_sub_add", "shytokryto_profile_delete")
            )
            vps_tool = next(t for t in tools if t["name"] == "shytokryto_vps_status")
            assert "update" in vps_tool["inputSchema"]["properties"]["action"]["enum"], vps_tool

            for req_id, tool_name, tool_args in (
                (4, "shytokryto_profile_list", {}),
                (5, "shytokryto_settings_get", {}),
                (6, "shytokryto_rule_list", {}),
                (7, "shytokryto_sub_manage", {"action": "list"}),
                (21, "shytokryto_browser", {"action": "list"}),
                (22, "shytokryto_profile_edit", {"action": "subs_list"}),
                (23, "shytokryto_docs", {"action": "list", "lang": "ru"}),
                (24, "shytokryto_app_ui", {"action": "state"}),
                (25, "shytokryto_discover", {"action": "lookup", "query": "steam", "offline": True}),
            ):
                _send_jsonl(proc, {"jsonrpc": "2.0", "id": req_id, "method": "tools/call", "params": {"name": tool_name, "arguments": tool_args}})
                call_resp = _recv_jsonl(proc)
                res = call_resp["result"]
                assert res["isError"] is False, f"{tool_name} returned error: {res}"
                assert isinstance(res["content"][0]["text"], str) and res["content"][0]["text"]

            # Test settings_set with 4-mode menubar-tint-mode + game_manage add/remove
            for tm in ("monochrome", "always-colored-full", "monochrome-full", "always-colored"):
                _send_jsonl(proc, {"jsonrpc": "2.0", "id": 8, "method": "tools/call", "params": {"name": "shytokryto_settings_set", "arguments": {"key": "menubar-tint-mode", "value": tm}}})
                assert _recv_jsonl(proc)["result"]["isError"] is False
                _send_jsonl(proc, {"jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": {"name": "shytokryto_settings_get", "arguments": {"key": "menubar-tint-mode"}}})
                assert json.loads(_recv_jsonl(proc)["result"]["content"][0]["text"])["menubar-tint-mode"] == tm

            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 11, "method": "tools/call", "params": {"name": "shytokryto_game_manage", "arguments": {"action": "add", "name": "TestMcpGame", "domains": "mcp-game.example.com"}}})
            assert _recv_jsonl(proc)["result"]["isError"] is False
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 12, "method": "tools/call", "params": {"name": "shytokryto_game_manage", "arguments": {"action": "remove", "target": "TestMcpGame"}}})
            assert _recv_jsonl(proc)["result"]["isError"] is False

            # Security guards: flag-injection, disallowed setting, and Kill Switch off disabled in MCP
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 13, "method": "tools/call", "params": {"name": "shytokryto_route_set", "arguments": {"group": "--help", "target": "vps"}}})
            assert _recv_jsonl(proc)["result"]["isError"] is True
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 14, "method": "tools/call", "params": {"name": "shytokryto_settings_set", "arguments": {"key": "githubUpdateToken", "value": "bad"}}})
            assert _recv_jsonl(proc)["result"]["isError"] is True
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 16, "method": "tools/call", "params": {"name": "shytokryto_killswitch", "arguments": {"action": "off"}}})
            assert _recv_jsonl(proc)["result"]["isError"] is True
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 17, "method": "tools/call", "params": {"name": "shytokryto_diag_fix", "arguments": {"target": "ks_off"}}})
            assert _recv_jsonl(proc)["result"]["isError"] is True

            # JSON-RPC batch and non-object request compliance
            assert proc.stdin is not None and proc.stdout is not None
            proc.stdin.write((json.dumps([{"jsonrpc": "2.0", "id": 18, "method": "ping"}]) + "\n").encode("utf-8"))
            proc.stdin.flush()
            assert _recv_jsonl(proc) == [{"jsonrpc": "2.0", "id": 18, "result": {}}]
            proc.stdin.write(b"123\n")
            proc.stdin.flush()
            assert _recv_jsonl(proc)["error"]["code"] == -32600
            # Request with explicit "id": null must return an error response, not be silently dropped
            proc.stdin.write((json.dumps({"jsonrpc": "2.0", "id": None, "method": ""}) + "\n").encode("utf-8"))
            proc.stdin.flush()
            null_id_resp = _recv_jsonl(proc)
            assert null_id_resp["id"] is None and null_id_resp["error"]["code"] == -32600
            # Non-header text with ':' in JSONL mode must return -32700 without swallowing the next JSONL line
            proc.stdin.write(b"foo:bar\n")
            proc.stdin.flush()
            assert _recv_jsonl(proc)["error"]["code"] == -32700
            _send_jsonl(proc, {"jsonrpc": "2.0", "id": 19, "method": "ping"})
            assert _recv_jsonl(proc) == {"jsonrpc": "2.0", "id": 19, "result": {}}

            # Multi-header Content-Length LSP framing + recovery after invalid Content-Length
            proc.stdin.write(b"Content-Type: application/vscode-jsonrpc\r\nContent-Length: 0\r\n\r\n")
            proc.stdin.flush()
            inv_hdr = proc.stdout.readline().decode("ascii")
            assert inv_hdr.lower().startswith("content-length:")
            inv_len = int(inv_hdr.split(":", 1)[1].strip())
            while proc.stdout.readline().strip():
                pass
            inv_err = json.loads(proc.stdout.read(inv_len).decode("utf-8"))
            assert inv_err["error"]["code"] == -32700

            lsp_body = json.dumps({"jsonrpc": "2.0", "id": 15, "method": "ping"}).encode("utf-8")
            proc.stdin.write(
                f"Content-Type: application/vscode-jsonrpc; charset=utf-8\r\nContent-Length: {len(lsp_body)}\r\n\r\n".encode("ascii")
                + lsp_body
            )
            proc.stdin.flush()
            hdr = proc.stdout.readline().decode("ascii")
            assert hdr.lower().startswith("content-length:")
            length = int(hdr.split(":", 1)[1].strip())
            while proc.stdout.readline().strip():
                pass
            framed = json.loads(proc.stdout.read(length).decode("utf-8"))
            assert framed == {"jsonrpc": "2.0", "id": 15, "result": {}}

            proc.stdin.close()
            assert proc.wait(timeout=10) == 0
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait(timeout=5)


def test_direct_install_and_no_mise_regression() -> None:
    if str(ROOT / "cli") not in sys.path:
        sys.path.insert(0, str(ROOT / "cli"))
    import shytokryto as cli_mod

    mh_assets = [
        {"name": "mihomo-darwin-amd64-compatible-v1.19.36.gz", "browser_download_url": "https://example.com/compat.gz"},
        {"name": "mihomo-darwin-amd64-v1-go124-v1.19.36.gz", "browser_download_url": "https://example.com/go124.gz"},
        {"name": "mihomo-darwin-amd64-v1.19.36.gz", "browser_download_url": "https://example.com/amd64.gz"},
        {"name": "mihomo-darwin-arm64-go124-v1.19.36.gz", "browser_download_url": "https://example.com/arm_go.gz"},
        {"name": "mihomo-darwin-arm64-v1.19.36.gz", "browser_download_url": "https://example.com/arm64.gz"},
    ]
    assert cli_mod._select_github_release_asset("mihomo", mh_assets, "arm64", "v1.19.36")["name"] == "mihomo-darwin-arm64-v1.19.36.gz"
    assert cli_mod._select_github_release_asset("mihomo", mh_assets, "amd64", "v1.19.36")["name"] == "mihomo-darwin-amd64-v1.19.36.gz"

    sb_assets = [
        {"name": "sing-box-1.14.12-darwin-amd64-legacy-macos-10.13.tar.gz", "browser_download_url": "https://example.com/legacy.tar.gz"},
        {"name": "sing-box-1.14.12-darwin-amd64.tar.gz", "browser_download_url": "https://example.com/sb-amd64.tar.gz"},
        {"name": "sing-box-1.14.12-darwin-arm64.tar.gz", "browser_download_url": "https://example.com/sb-arm64.tar.gz"},
    ]
    assert cli_mod._select_github_release_asset("sing-box", sb_assets, "arm64", "v1.14.12")["name"] == "sing-box-1.14.12-darwin-arm64.tar.gz"
    assert cli_mod._select_github_release_asset("sing-box", sb_assets, "amd64", "v1.14.12")["name"] == "sing-box-1.14.12-darwin-amd64.tar.gz"

    lulu_assets = [{"name": "LuLu_4.6.0.dmg", "browser_download_url": "https://example.com/lulu.dmg"}]
    assert cli_mod._select_github_release_asset("lulu", lulu_assets, "arm64", "v4.6.0")["name"] == "LuLu_4.6.0.dmg"

    with tempfile.TemporaryDirectory(prefix="shytokryto_sha_test_") as td:
        sample = pathlib.Path(td) / "bin.dat"
        sample.write_bytes(b"shytokryto-test-payload")
        good_hex = hashlib.sha256(b"shytokryto-test-payload").hexdigest()
        assert cli_mod._verify_sha256_digest(sample, f"sha256:{good_hex}") is True
        assert cli_mod._verify_sha256_digest(sample, "sha256:" + ("0" * 64)) is False
        assert cli_mod._verify_sha256_digest(sample, "bad-digest") is False

    r_sh = subprocess.run(["sh", "-n", str(ROOT / "install.sh")], capture_output=True, text=True, timeout=10)
    assert r_sh.returncode == 0, f"Root install.sh syntax check failed:\n{r_sh.stderr}"

    for rel in (
        "README.md",
        "README.en.md",
        "site/index.html",
        "site/llms-full.txt",
    ):
        txt = (ROOT / rel).read_text(encoding="utf-8")
        assert "raw.githubusercontent.com/twelve-months/shytokryto/main/install.sh" in txt, f"{rel} missing 1-line install.sh"
        assert "brew install --cask shytokryto" in txt, f"{rel} missing Homebrew Cask command"
        assert "scripts/install.sh --with-deps" in txt, f"{rel} missing non-mise scripts/install.sh --with-deps"

    for rel in (
        "cli/shytokryto.py",
        "cli/diag.py",
        "scripts/doctor.sh",
    ):
        txt = (ROOT / rel).read_text(encoding="utf-8")
        assert "mise run bootstrap" not in txt, f"{rel} still recommends `mise run bootstrap`"
        assert "mise run install-ks" not in txt, f"{rel} still recommends `mise run install-ks`"

    root_inst = (ROOT / "install.sh").read_text(encoding="utf-8")
    assert "sw_vers -productVersion" in root_inst, "install.sh must check macOS 15+"
    assert "xcode-select -p" in root_inst, "install.sh must guard /usr/bin/python3 with xcode-select -p"

    for swift_rel in (
        "macos/Sources/ConfigStore.swift",
        "macos/Sources/MenubarApp.swift",
        "macos/Sources/AppState+BrowsersAndDaemons.swift",
        "macos/Sources/AppState+ClashAPIAndFallback.swift",
        "macos/Sources/UIComponents.swift",
        "macos/Sources/AppUpdater.swift",
    ):
        stxt = (ROOT / swift_rel).read_text(encoding="utf-8")
        assert 'URL(fileURLWithPath: "/usr/bin/python3")' not in stxt, f"{swift_rel} still hardcodes /usr/bin/python3 Process URL"
        assert 'runExec("/usr/bin/python3"' not in stxt, f"{swift_rel} still hardcodes /usr/bin/python3 runExec"
        assert '"/usr/bin/python3 ' not in stxt, f"{swift_rel} still hardcodes /usr/bin/python3 shell call"

    build_src = (ROOT / "scripts" / "build.py").read_text(encoding="utf-8")
    assert "def compile_swift_universal(" in build_src and '"arm64"' in build_src and '"x86_64"' in build_src

    app_del_src = (ROOT / "macos" / "Sources" / "AppDelegate.swift").read_text(encoding="utf-8")
    assert "didReceive response: UNNotificationResponse" in app_del_src, "AppDelegate missing UNNotificationResponse click handler"

    menu_src = (ROOT / "macos" / "Sources" / "MenubarApp.swift").read_text(encoding="utf-8")
    assert "func armWakeGraceWindow(" in menu_src and "didWakeNotification" in menu_src, "MenubarApp missing wake notification grace window"

    app_bd_src = (ROOT / "macos" / "Sources" / "AppState+BrowsersAndDaemons.swift").read_text(encoding="utf-8")
    assert "func clearDeliveredDesktopNotifications(" in app_bd_src, "Missing stale notification cleanup helper"
    assert "category: .killSwitchFreeze" in app_bd_src and "importance: .critical" in app_bd_src, "Kill Switch freeze alert must carry explicit .critical importance"


def test_dep_update_reliability_invariants() -> None:
    cli_src = (ROOT / "cli" / "shytokryto.py").read_text(encoding="utf-8")
    assert "def _dep_log(" in cli_src, "cli/shytokryto.py missing _dep_log helper"
    assert "signal.SIGPIPE" in cli_src, "cmd_update must guard against SIGPIPE"
    assert "_read_brew_available_version(brew, token, _brew_env(auto_update=False), is_cask=is_cask)" in cli_src, (
        "_update_single_dep must pass auto_update=False after brew update"
    )
    single_dep_block = cli_src.split("def _update_single_dep(", 1)[1].split("def cmd_update(", 1)[0]
    assert "coreEngine" in single_dep_block and "token == active_engine" in single_dep_block, (
        "_update_single_dep must restart core only when updating the active engine"
    )

    ui_src = (ROOT / "macos" / "Sources" / "UIComponents.swift").read_text(encoding="utf-8")
    assert "PYTHONUNBUFFERED=1" in ui_src, "runBackgroundCommand must set PYTHONUNBUFFERED=1"
    assert "onOutputLine: ((String) -> Void)? = nil" in ui_src, (
        "runBackgroundCommand must expose onOutputLine callback"
    )

    menu_src = (ROOT / "macos" / "Sources" / "MenubarApp.swift").read_text(encoding="utf-8")
    dep_fn_block = menu_src.split("func updateDependencyInApp(", 1)[1].split("func applyConfigStoreToClashMi(", 1)[0]
    assert "updateEngineStage(lockId" in dep_fn_block, "updateDependencyInApp must update EngineLock stage live"
    assert "extendEngineLock(lockId" in dep_fn_block, "updateDependencyInApp must extend EngineLock timeout on output"


def run_all() -> bool:
    test_common_module_and_sandbox_isolation()
    test_sandboxed_cli_lifecycle()
    test_mcp_stdio_server()
    test_daemon_shell_invariants()
    test_direct_install_and_no_mise_regression()
    test_dep_update_reliability_invariants()
    print("[OK] CLI sandbox lifecycle, MCP stdio server, _common isolation, and daemon invariants passed")
    return True


if __name__ == "__main__":
    sys.exit(0 if run_all() else 1)
