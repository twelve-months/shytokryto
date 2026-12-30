#!/usr/bin/env python3
"""Python lint/ruff, shellcheck, documentation parity, rules_sync, diag, and sandbox CLI gates."""

from __future__ import annotations

import json
import os
import pathlib
import py_compile
import re
import shutil
import subprocess
import sys
import tempfile

from _helpers import (
    APPLY_SRC,
    CLI_COMMON_SRC,
    CLI_SRC,
    DIAG_SRC,
    DOCS_DIR,
    MCP_SRC,
    ROOT,
    RULES_SYNC_SRC,
    SUBGEN_SRC,
    VPS_OPS_SRC,
    load_rules_sync_module,
)


def check_python_syntax_and_ruff() -> bool:
    """B0a: Validate py_compile + ruff AST/unused checks across all Python files."""
    ok = True
    py_targets = [
        p
        for p in (
            APPLY_SRC,
            CLI_SRC,
            MCP_SRC,
            DIAG_SRC,
            RULES_SYNC_SRC,
            CLI_COMMON_SRC,
            ROOT / "scripts" / "build.py",
            ROOT / "scripts" / "build_site.py",
            SUBGEN_SRC,
            VPS_OPS_SRC,
            *sorted((ROOT / "tests").glob("*.py")),
        )
        if p.exists()
    ]
    for pyf in py_targets:
        try:
            py_compile.compile(str(pyf), doraise=True)
        except py_compile.PyCompileError as exc:
            print(f"[FAIL] py_compile {pyf.name}:\n{exc}", file=sys.stderr)
            ok = False
    if shutil.which("ruff"):
        r_ruff = subprocess.run(
            ["ruff", "check", "--select", "E9,F63,F7,F82,F401,F841", *[str(p) for p in py_targets]],
            capture_output=True,
            text=True,
        )
        if r_ruff.returncode != 0:
            print(f"[FAIL] ruff check:\n{r_ruff.stdout}{r_ruff.stderr}", file=sys.stderr)
            ok = False
    if ok and pathlib.Path("/usr/bin/python3").exists():
        r_py39 = subprocess.run(
            [
                "/usr/bin/python3",
                "-c",
                "import sys; sys.path.insert(0, 'cli'); import _common, rules_sync, apply, diag, shytokryto, shytokryto_mcp",
            ],
            cwd=str(ROOT),
            capture_output=True,
            text=True,
            timeout=15,
        )
        if r_py39.returncode != 0:
            print(f"[FAIL] /usr/bin/python3 compatibility check failed:\n{r_py39.stdout}{r_py39.stderr}", file=sys.stderr)
            ok = False
    if ok:
        ruff_tag = " + ruff" if shutil.which("ruff") else ""
        print(f"[OK] Python syntax{ruff_tag} clean ({len(py_targets)} files)")
    return ok


def check_shellcheck() -> bool:
    """B0b: Run shellcheck -S warning on installer, doctor, VPS setup, and macOS daemons."""
    if not shutil.which("shellcheck"):
        return True
    sh_files = [
        p
        for p in (
            ROOT / "install.sh",
            ROOT / "scripts" / "install.sh",
            ROOT / "scripts" / "doctor.sh",
            ROOT / "vps" / "setup-vps.sh",
            ROOT / "macos" / "daemons" / "shytokryto-killswitch.sh",
            ROOT / "macos" / "daemons" / "shytokryto-cored.sh",
            ROOT / "macos" / "daemons" / "install.sh",
        )
        if p.exists()
    ]
    if not sh_files:
        return True
    r = subprocess.run(["shellcheck", "-S", "warning", *[str(p) for p in sh_files]], capture_output=True, text=True)
    if r.returncode != 0:
        print(f"[FAIL] shellcheck:\n{r.stdout}{r.stderr}", file=sys.stderr)
        return False
    print(f"[OK] shellcheck clean ({len(sh_files)} scripts)")
    return True


def check_docs() -> bool:
    """B0c + B20: Verify RU/EN guide parity, local image assets, and RabbitHole package links."""
    if not DOCS_DIR.exists():
        return True
    ok = True
    ru_files = sorted(DOCS_DIR.glob("*.md"))
    ru_names = [p.name for p in ru_files]
    en_names = sorted(p.name for p in (DOCS_DIR / "en").glob("*.md")) if (DOCS_DIR / "en").exists() else []
    all_md = list(ru_files)
    if (DOCS_DIR / "en").exists():
        all_md.extend(sorted((DOCS_DIR / "en").glob("*.md")))
    missing_imgs = []
    for mf in all_md:
        txt = mf.read_text(encoding="utf-8")
        for rel in re.findall(r"!\[[^\]]*\]\(([^)]+)\)", txt):
            if not rel.startswith("http") and not (mf.parent / rel).exists():
                missing_imgs.append(f"{mf.relative_to(DOCS_DIR)} -> {rel}")
    if en_names != ru_names:
        print(f"[FAIL] Localized docs mismatch: RU={ru_names}, EN={en_names}", file=sys.stderr)
        ok = False
    elif len(ru_names) < 13:
        print(f"[FAIL] Expected 13 guides (00..12) in docs/, found {len(ru_names)}: {ru_names}", file=sys.stderr)
        ok = False
    elif missing_imgs:
        print("[FAIL] Missing docs images:\n  " + "\n  ".join(missing_imgs), file=sys.stderr)
        ok = False
    else:
        print(f"[OK] Docs clean ({len(ru_files)} RU + {len(en_names)} EN guides, all image assets verified)")

    for doc_rel in ("docs/03-mobile.md", "docs/en/03-mobile.md"):
        doc_txt = (ROOT / doc_rel).read_text(encoding="utf-8")
        if "com.rabbithole.RabbitHole" not in doc_txt:
            print(f"[FAIL] Regression gate B20: {doc_rel} missing com.rabbithole.RabbitHole Google Play URL", file=sys.stderr)
            ok = False
    for any_doc in DOCS_DIR.rglob("*.md"):
        if "com.rabbithole.client" in any_doc.read_text(encoding="utf-8"):
            print(f"[FAIL] Regression gate B20: deprecated com.rabbithole.client still present in {any_doc.relative_to(ROOT)}", file=sys.stderr)
            ok = False
    return ok


def run_sandbox_cli_and_rules_gates() -> bool:
    """B1, B3, B9b, B17/B18/B22 rules_sync, and B24 CLI round-trip in isolated sandboxes."""
    ok = True
    with tempfile.TemporaryDirectory(prefix="shytokryto_cli_reg_") as reg_dir_str:
        reg_dir = pathlib.Path(reg_dir_str)
        reg_sup = reg_dir / "support"
        reg_rules = reg_sup / "rules"
        reg_sup.mkdir(parents=True, exist_ok=True)
        reg_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=reg_dir_str)

        # B1. rules_sync --offline
        if RULES_SYNC_SRC.exists():
            rr = subprocess.run(
                [sys.executable, str(RULES_SYNC_SRC), "--offline", "--out-dir", str(reg_rules), "--status", str(reg_sup / "rules_status.json")],
                env=reg_env,
                capture_output=True,
                text=True,
                timeout=60,
            )
            rs_path = reg_sup / "rules_status.json"
            if rr.returncode != 0 or not rs_path.exists():
                print(f"[FAIL] Regression gate B1: rules_sync --offline failed:\n{rr.stdout}{rr.stderr}", file=sys.stderr)
                ok = False
            else:
                rs_obj = json.loads(rs_path.read_text(encoding="utf-8"))
                if rs_obj.get("lastCheckedAt") != 0 or rs_obj.get("offlineBootstrapOnly") is not True:
                    print(f"[FAIL] Regression gate B1: rules_status.json bad offline flags: {rs_obj}", file=sys.stderr)
                    ok = False

            rs_mod = load_rules_sync_module("shytokryto_rules_sync_test")
            # B17: SRS / MRS binary magic validation
            if (
                rs_mod._is_valid_ruleset_binary("x.srs", b"SRS\x02abcd") is not True
                or rs_mod._is_valid_ruleset_binary("x.srs", b"bad!") is not False
                or rs_mod._is_valid_ruleset_binary("x.mrs", b"\x28\xb5\x2f\xfdrest") is not True
                or rs_mod._is_valid_ruleset_binary("x.mrs", b"html") is not False
            ):
                print("[FAIL] Regression gate B17: rules_sync._is_valid_ruleset_binary check failed", file=sys.stderr)
                ok = False

            # B18: Preserve existing .mrs when mihomo binary absent
            with tempfile.TemporaryDirectory(prefix="shytokryto_mrs_keep_") as mtd_rs:
                td_rs = pathlib.Path(mtd_rs)
                keep_mrs = td_rs / "test-tag.mrs"
                keep_mrs.write_bytes(b"\x28\xb5\x2f\xfdKEEP")
                rs_mod._compile_domain_srs("test-tag", ["example.com"], td_rs, "", "", 0o600)
                if not keep_mrs.exists() or keep_mrs.read_bytes() != b"\x28\xb5\x2f\xfdKEEP":
                    print("[FAIL] Regression gate B18: rules_sync.py wiped existing .mrs when mh_bin is empty", file=sys.stderr)
                    ok = False

            # B22: CitizenLab allowed_tlds + bl_changed + BY/XN--90AIS/AZ TLD preservation
            cl_out, _ = rs_mod._extract_citizenlab_checked(
                b"url,category_code\nhttps://leak.ru/a,NEWS\nhttps://good.az/b,NEWS\nhttps://bad.com/c,NEWS\n",
                ["baseline-only.io"],
                exclude_suffixes=(),
                allowed_tlds=(".az",),
            )
            rs_src = RULES_SYNC_SRC.read_text(encoding="utf-8")
            if (
                cl_out is None
                or "good.az" not in cl_out
                or "baseline-only.io" not in cl_out
                or "leak.ru" in cl_out
                or "bad.com" in cl_out
                or "bl_changed" not in rs_src
                or not rs_mod._is_clean_domain("by", allow_tlds=True)
                or not rs_mod._is_clean_domain("xn--90ais", allow_tlds=True)
                or not rs_mod._is_clean_domain("az", allow_tlds=True)
                or rs_mod._is_clean_domain("by", allow_tlds=False)
                or rs_mod._filter_clean_baseline(["by", "xn--90ais", "az"], allow_tlds=True) != ["az", "by", "xn--90ais"]
            ):
                print(f"[FAIL] Regression gate B22: CitizenLab allowed_tlds / bl_changed / TLD check failed: {cl_out}", file=sys.stderr)
                ok = False

            # jsDelivr mirror conversion + enriched offline BY/AZ/RU baselines check
            m_url = rs_mod._jsdelivr_mirror_url("https://raw.githubusercontent.com/runetfreedom/russia-blocked-geoip/release/srs/re-filter.srs")
            if m_url != "https://cdn.jsdelivr.net/gh/runetfreedom/russia-blocked-geoip@release/srs/re-filter.srs":
                print(f"[FAIL] rules_sync _jsdelivr_mirror_url mismatch: {m_url}", file=sys.stderr)
                ok = False
            if (
                "azericard.com" not in rs_mod.AZ_DOMAINS_BASELINE
                or "bepaid.by" not in rs_mod.BY_DOMAINS_BASELINE
                or "ru-blocked-ip" not in rs_mod.REMOTE_SOURCES
                or not (reg_rules / "by-domains.json").exists()
                or not (reg_rules / "az-domains.json").exists()
            ):
                print("[FAIL] rules_sync enriched BY/AZ baselines or ru-blocked-ip source missing", file=sys.stderr)
                ok = False

            # Multi-source GeoIP helper & strict per-country separation checks
            collapsed_cidrs = rs_mod._parse_and_collapse_cidrs([
                b"# comment\n10.0.0.0/8\n127.0.0.0/8\n192.168.1.0/24\n203.0.113.0/24\n1.0.0.0/25\n1.0.0.128/25\n2a02:6b8::/32\n2a02:6b8::/48\n"
            ])
            if collapsed_cidrs != ["1.0.0.0/24", "2a02:6b8::/32"]:
                print(f"[FAIL] rules_sync _parse_and_collapse_cidrs unexpected output: {collapsed_cidrs}", file=sys.stderr)
                ok = False
            multi_srcs = getattr(rs_mod, "MULTI_GEOIP_SOURCES", {})
            if set(multi_srcs.keys()) != {"ru", "by", "az"}:
                print(f"[FAIL] rules_sync MULTI_GEOIP_SOURCES unexpected keys: {set(multi_srcs.keys())}", file=sys.stderr)
                ok = False
            else:
                for cc_key, m_cfg in multi_srcs.items():
                    urls_list = m_cfg.get("urls") or []
                    other_ccs = [o for o in ("ru", "by", "az") if o != cc_key]
                    if len(urls_list) < 3 or any(f"/{o}." in u for o in other_ccs for u in urls_list):
                        print(f"[FAIL] rules_sync MULTI_GEOIP_SOURCES leaked cross-country URLs for {cc_key}: {urls_list}", file=sys.stderr)
                        ok = False

        # B25: DEFAULT_GAMES parity between cli/shytokryto.py and macos/Sources/ConfigStore.swift + anti-pollution check
        cli_src_txt = CLI_SRC.read_text(encoding="utf-8")
        swift_cfg_txt = (ROOT / "macos" / "Sources" / "ConfigStore.swift").read_text(encoding="utf-8")
        m_cli_games = re.search(r"DEFAULT_GAMES\s*=\s*(\[[\s\S]*?\n\])", cli_src_txt)
        m_swift_games = re.search(r"static let defaultGames:\s*\[GameEntry\]\s*=\s*\[([\s\S]*?)\n\s*\]", swift_cfg_txt)
        if not m_cli_games or not m_swift_games:
            print("[FAIL] Gate B25: unable to locate DEFAULT_GAMES in CLI or defaultGames in ConfigStore.swift", file=sys.stderr)
            ok = False
        else:
            import ast
            cli_games = ast.literal_eval(m_cli_games.group(1))
            swift_games = [
                {"name": gm[0], "domains": ast.literal_eval("[" + gm[1] + "]")}
                for gm in re.findall(r'GameEntry\(\s*name:\s*"([^"]+)",\s*domains:\s*\[([^\]]+)\]', m_swift_games.group(1))
            ]
            expected_names = ["Steam", "Roblox", "MLBB", "Riot Games", "Epic Games", "Battle.net", "EA", "Supercell"]
            forbidden_game_domains = {
                "s3.amazonaws.com", "amazonaws.com", "cloudflare.com", "akamaihd.net",
                "byteoversea.com", "youtube.com", "googlevideo.com", "ipify.org", "one.one.one.one",
            }
            all_game_domains = {d for g in cli_games for d in g["domains"]}
            if (
                [g["name"] for g in cli_games] != expected_names
                or [(g["name"], g["domains"]) for g in cli_games] != [(g["name"], g["domains"]) for g in swift_games]
                or "steamgames.com" not in cli_games[0]["domains"]
                or bool(all_game_domains & forbidden_game_domains)
            ):
                print(
                    f"[FAIL] Gate B25: DEFAULT_GAMES Swift/CLI parity or cleanliness mismatch: cli={cli_games} swift={swift_games}",
                    file=sys.stderr,
                )
                ok = False

        # B3 / B4: diag.py --json fixActions + human error strings
        if DIAG_SRC.exists():
            dr = subprocess.run([sys.executable, str(DIAG_SRC), "--json"], env=reg_env, capture_output=True, text=True, timeout=60)
            dr_out = (dr.stdout or "") + (dr.stderr or "")
            if dr.returncode != 0:
                print(f"[FAIL] Regression gate B3: diag.py --json exited {dr.returncode}:\n{dr.stderr}", file=sys.stderr)
                ok = False
            else:
                try:
                    dobj = json.loads(dr.stdout)
                    items = dobj.get("items") if isinstance(dobj, dict) else dobj
                    if not isinstance(items, list) or not items:
                        print("[FAIL] Regression gate B3: diag.py --json returned empty/invalid items", file=sys.stderr)
                        ok = False
                    else:
                        for it in items:
                            fa = it.get("fixActions") or []
                            if not isinstance(fa, list) or any(not isinstance(a, dict) or not a.get("id") or not a.get("label") for a in fa):
                                print(f"[FAIL] Regression gate B3: invalid fixActions format in {it.get('id')}: {fa}", file=sys.stderr)
                                ok = False
                                break
                except Exception as exc:
                    print(f"[FAIL] Regression gate B3: diag.py --json JSON parse error: {exc}", file=sys.stderr)
                    ok = False
            if "<urlopen error" in dr_out:
                print("[FAIL] Regression gate B4: raw '<urlopen error' surfaced in diag.py output", file=sys.stderr)
                ok = False

    # B9b CLI check
    with tempfile.TemporaryDirectory(prefix="shytokryto_b9_cli_") as cli_sb:
        cli_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=cli_sb)
        r_g1 = subprocess.run([sys.executable, str(CLI_SRC), "get", "forbid-direct-ru", "--json"], env=cli_env, capture_output=True, text=True, timeout=15)
        r_s1 = subprocess.run([sys.executable, str(CLI_SRC), "set", "forbid-direct-ru", "off", "--json"], env=cli_env, capture_output=True, text=True, timeout=15)
        r_g2 = subprocess.run([sys.executable, str(CLI_SRC), "get", "forbid-direct-ru", "--json"], env=cli_env, capture_output=True, text=True, timeout=15)
        r_fb = subprocess.run([sys.executable, str(CLI_SRC), "vps", "sni-fallback", "status", "--json"], env=cli_env, capture_output=True, text=True, timeout=15)
        if (
            r_g1.returncode != 0
            or r_s1.returncode != 0
            or r_g2.returncode != 0
            or r_fb.returncode != 0
            or '"forbid-direct-ru": true' not in r_g1.stdout.lower()
            or '"forbid-direct-ru": false' not in r_g2.stdout.lower()
            or '"enabled": false' not in r_fb.stdout.lower()
        ):
            print(f"[FAIL] Regression gate B9b: sandboxed CLI checks failed:\n{r_g1.stdout}{r_s1.stdout}{r_g2.stdout}{r_fb.stdout}{r_s1.stderr}", file=sys.stderr)
            ok = False

    # B24 CLI backup + settings + rule/game enabled state round-trip
    with tempfile.TemporaryDirectory(prefix="shytokryto_b24_cli_") as b24_sbx:
        b24_env = {**os.environ, "SHYTOKRYTO_SANDBOX_DIR": b24_sbx, "HOME": b24_sbx}
        b24_bkp = str(pathlib.Path(b24_sbx) / "bkp.json")
        b24_cmds = [
            [sys.executable, str(CLI_SRC), "reset", "--yes"],
            [sys.executable, str(CLI_SRC), "set", "always-show-qr", "on"],
            [sys.executable, str(CLI_SRC), "set", "auto-generate-profile-name", "off"],
            [sys.executable, str(CLI_SRC), "set", "transport", "xhttp"],
            [sys.executable, str(CLI_SRC), "set", "mode", "vpn_only"],
            [sys.executable, str(CLI_SRC), "rule", "add", "DOMAIN-SUFFIX", "paused-cli.example.com", "direct"],
            [sys.executable, str(CLI_SRC), "rule", "disable", "1"],
            [sys.executable, str(CLI_SRC), "game", "disable", "1"],
            [sys.executable, str(CLI_SRC), "backup", "export", b24_bkp],
            [sys.executable, str(CLI_SRC), "reset", "--yes"],
            [sys.executable, str(CLI_SRC), "backup", "import", b24_bkp],
        ]
        cli_ok = True
        for bc in b24_cmds:
            br = subprocess.run(bc, env=b24_env, capture_output=True, text=True)
            if br.returncode != 0:
                print(f"[FAIL] Regression gate B24 CLI command {bc} failed:\n{br.stderr}", file=sys.stderr)
                ok = False
                cli_ok = False
                break
        if cli_ok:
            g_set = subprocess.run([sys.executable, str(CLI_SRC), "get", "--json"], env=b24_env, capture_output=True, text=True)
            g_rul = subprocess.run([sys.executable, str(CLI_SRC), "rule", "list", "--json"], env=b24_env, capture_output=True, text=True)
            g_gam = subprocess.run([sys.executable, str(CLI_SRC), "game", "list", "--json"], env=b24_env, capture_output=True, text=True)
            try:
                set_d = json.loads(g_set.stdout)
                rul_d = json.loads(g_rul.stdout)
                gam_d = json.loads(g_gam.stdout)
                if (
                    set_d.get("always-show-qr") is not True
                    or set_d.get("auto-generate-profile-name") is not False
                    or set_d.get("transport") != "xhttp"
                    or set_d.get("mode") != "vpn_only"
                    or not any(r.get("value") == "paused-cli.example.com" and r.get("enabled") is False for r in rul_d)
                    or not any(g.get("enabled") is False for g in gam_d)
                ):
                    print(f"[FAIL] Regression gate B24 CLI round-trip mismatch: settings={set_d}", file=sys.stderr)
                    ok = False
            except Exception as b24_parse_exc:
                print(f"[FAIL] Regression gate B24 CLI JSON parse error: {b24_parse_exc}", file=sys.stderr)
                ok = False

    return ok


def run_b7_b8_swift_cli_gates(test_bin: pathlib.Path) -> bool:
    """B7 encrypted AES-256-GCM backup round-trip + B8 sandbox reset/uninstall against compiled Swift binary."""
    ok = True

    # B7 Encrypted Backup Round-Trip Test (CLI + SecretsVault AES-256-GCM)
    with tempfile.TemporaryDirectory(prefix="shytokryto_bkp_test_") as bkp_dir:
        bkp_root = pathlib.Path(bkp_dir)
        bkp_sup = bkp_root / "support"
        bkp_sup.mkdir(parents=True, exist_ok=True)
        bkp_file = bkp_root / "test-enc.shytokryto.json"
        sub_id = "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE"
        test_uuid = "12345678-1234-4123-8123-123456789abc"
        (bkp_sup / "config_state.json").write_text(
            json.dumps({
                "schemaVersion": 2,
                "serverIp": "203.0.113.10",
                "serverName": "edge.example.com",
                "vpsCountryCode": "DE",
                "openWindowOnLaunch": False,
                "subscriptions": [{"id": sub_id, "name": "TestSub", "enabled": True}],
                "profiles": [{"id": "11111111-1111-4111-8111-111111111111", "name": "Вега", "routingMode": "dual", "enabledDirections": ["RU"]}],
                "activeProfileId": "11111111-1111-4111-8111-111111111111",
                "selectedProfileId": "11111111-1111-4111-8111-111111111111",
            }),
            encoding="utf-8",
        )
        (bkp_sup / "secrets_runtime.json").write_text(
            json.dumps({
                "uuid": test_uuid,
                "publicKey": "DummyPubKey1234567890",
                "shortId": "abcd1234",
                "hy2Password": "DummyHy2Pass!",
                "panel3xuiUsername": "adm-testuser",
                "panel3xuiPassword": "SecretPanelPass!",
                "clashApiSecret": "clash-test-secret",
                "vpnSubUrl": "https://sub.example.com/tok",
                "subUrlsById": {sub_id: "https://sub.example.com/tok"},
                "remoteSubTokensByProfileId": {"11111111-1111-4111-8111-111111111111": "RemoteTokSecret123456"},
            }),
            encoding="utf-8",
        )
        bkp_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=bkp_dir, SHYTOKRYTO_APP_BIN=str(test_bin))
        r_sync1 = subprocess.run([str(test_bin), "--cli-sync-vault"], env=bkp_env, capture_output=True, text=True, timeout=15)
        r_exp = subprocess.run([sys.executable, str(CLI_SRC), "backup", "export", str(bkp_file), "--password", "TestPass#2026"], env=bkp_env, capture_output=True, text=True, timeout=20)
        bkp_raw_txt = bkp_file.read_text(encoding="utf-8") if bkp_file.exists() else ""
        try:
            bkp_env_obj = json.loads(bkp_raw_txt) if bkp_raw_txt else {}
        except Exception:
            bkp_env_obj = {}
        if (
            r_sync1.returncode != 0
            or r_exp.returncode != 0
            or bkp_env_obj.get("encrypted") is not True
            or test_uuid in bkp_raw_txt
            or "SecretPanelPass!" in bkp_raw_txt
            or "RemoteTokSecret123456" in bkp_raw_txt
        ):
            print(f"[FAIL] Regression gate B7: encrypted backup export check failed (rc={r_exp.returncode})\n{r_exp.stdout}{r_exp.stderr}", file=sys.stderr)
            ok = False
        else:
            shutil.rmtree(bkp_sup, ignore_errors=True)
            shutil.rmtree(bkp_root / "config", ignore_errors=True)
            bkp_sup.mkdir(parents=True, exist_ok=True)
            (bkp_sup / "provider_cache.json").write_text("[]", encoding="utf-8")
            r_imp = subprocess.run([sys.executable, str(CLI_SRC), "backup", "import", str(bkp_file), "--password", "TestPass#2026"], env=bkp_env, capture_output=True, text=True, timeout=20)
            (bkp_sup / "secrets_runtime.json").unlink(missing_ok=True)
            r_pull = subprocess.run([str(test_bin), "--cli-sync-vault", "--pull"], env=bkp_env, capture_output=True, text=True, timeout=15)
            restored_rt = json.loads((bkp_sup / "secrets_runtime.json").read_text(encoding="utf-8")) if (bkp_sup / "secrets_runtime.json").exists() else {}
            if (
                r_imp.returncode != 0
                or r_pull.returncode != 0
                or restored_rt.get("uuid") != test_uuid
                or restored_rt.get("panel3xuiUsername") != "adm-testuser"
                or restored_rt.get("subUrlsById", {}).get(sub_id) != "https://sub.example.com/tok"
                or restored_rt.get("remoteSubTokensByProfileId", {}).get("11111111-1111-4111-8111-111111111111") != "RemoteTokSecret123456"
            ):
                print(f"[FAIL] Regression gate B7: encrypted backup restore mismatch: {restored_rt}\n{r_imp.stdout}{r_imp.stderr}", file=sys.stderr)
                ok = False
            else:
                print("[OK] Regression gate B7 passed (encrypted AES-256-GCM backup export/import + SecretsVault restore)")

    # B8 Sandbox-Safe CLI Reset & Uninstall Test
    with tempfile.TemporaryDirectory(prefix="shytokryto_rst_test_") as rst_dir:
        rst_root = pathlib.Path(rst_dir)
        rst_sup = rst_root / "support"
        rst_cfg = rst_root / "config"
        rst_sup.mkdir(parents=True, exist_ok=True)
        rst_cfg.mkdir(parents=True, exist_ok=True)
        (rst_sup / "config_state.json").write_text(
            json.dumps({
                "schemaVersion": 2,
                "serverIp": "203.0.113.10",
                "profiles": [{"id": "11111111-1111-4111-8111-111111111111", "name": "Вега", "routingMode": "dual"}],
            }),
            encoding="utf-8",
        )
        (rst_sup / "secrets_runtime.json").write_text(json.dumps({"uuid": "11111111-2222-3333-4444-555555555555"}), encoding="utf-8")
        (rst_cfg / "vault.key").write_text("dummy", encoding="utf-8")
        rst_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=rst_dir)
        r_rst = subprocess.run([sys.executable, str(CLI_SRC), "reset", "--yes", "--json"], env=rst_env, capture_output=True, text=True, timeout=15)
        r_st = json.loads((rst_sup / "config_state.json").read_text(encoding="utf-8")) if (rst_sup / "config_state.json").exists() else {}
        if r_rst.returncode != 0 or r_st.get("serverIp") or (rst_sup / "secrets_runtime.json").exists():
            print(f"[FAIL] Regression gate B8: sandbox cli reset failed:\n{r_rst.stdout}{r_rst.stderr}", file=sys.stderr)
            ok = False
        else:
            r_uni = subprocess.run([sys.executable, str(CLI_SRC), "uninstall", "--yes", "--json"], env=rst_env, capture_output=True, text=True, timeout=15)
            if r_uni.returncode != 0 or rst_sup.exists() or rst_cfg.exists():
                print(f"[FAIL] Regression gate B8: sandbox cli uninstall failed:\n{r_uni.stdout}{r_uni.stderr}", file=sys.stderr)
                ok = False
            else:
                print("[OK] Regression gate B8 passed (sandboxed CLI reset & uninstall + VPS access management checks)")

    return ok


def check_agent_prose_gates() -> bool:
    """B27: Verify Progressive Disclosure agent instruction budgets, line lengths, links, MCP parity, and site/AGENTS exclusion."""
    ok = True
    prose_budgets = [
        (ROOT / "AGENTS.md", 16_384, 512),
        (ROOT / "CLAUDE.md", 4_096, 128),
        (ROOT / "macos" / "AGENTS.md", 10_240, 256),
        (ROOT / "vps" / "AGENTS.md", 10_240, 256),
        (ROOT / "cli" / "AGENTS.md", 10_240, 256),
        (ROOT / "site" / "AGENTS.md", 10_240, 256),
        (ROOT / "macos" / "Assets" / "ai-prompt-ru.md", 10_240, 2_001),
        (ROOT / "macos" / "Assets" / "ai-prompt-en.md", 10_240, 2_001),
    ]
    mcp_txt = MCP_SRC.read_text(encoding="utf-8")
    real_mcp_tools = set(re.findall(r'"name":\s*"(shytokryto_[a-z0-9_]+)"', mcp_txt))
    if len(real_mcp_tools) != 31:
        print(f"[FAIL] Gate B27: expected 31 MCP tools in {MCP_SRC.name}, found {len(real_mcp_tools)}", file=sys.stderr)
        ok = False
    allowed_shy_ids = real_mcp_tools | {"shytokryto_mcp", "shytokryto_subgen", "shytokryto_cored", "shytokryto_killswitch"}

    forbidden_tokens = ("Gemini CLI", "топ-7", "top 7", "http://ya.ru", "sub toggle", "--dry-run", "Design &amp; engineering")
    legacy_agy_qualifiers = re.compile(r"устаревш|legacy|очищ|clean|prun|мигр|migrat", re.I)

    for fp, max_bytes, min_chars in prose_budgets:
        rel = fp.relative_to(ROOT)
        if not fp.is_file():
            print(f"[FAIL] Gate B27: missing agent prose file {rel}", file=sys.stderr)
            ok = False
            continue
        raw_bytes = fp.read_bytes()
        txt = raw_bytes.decode("utf-8")
        if len(raw_bytes) > max_bytes or len(txt) < min_chars:
            print(f"[FAIL] Gate B27: {rel} size out of bounds ({len(raw_bytes)} B / {len(txt)} chars; max {max_bytes} B, min {min_chars} chars)", file=sys.stderr)
            ok = False

        in_fence = False
        for lineno, line in enumerate(txt.splitlines(), 1):
            if line.strip().startswith("```"):
                in_fence = not in_fence
                continue
            if in_fence:
                continue
            if len(line) > 650:
                print(f"[FAIL] Gate B27: {rel}:{lineno} exceeds 650 chars ({len(line)} chars — split long bullet)", file=sys.stderr)
                ok = False
            for raw_t in re.findall(r"\[[^\]]*\]\(([^)]+)\)", line):
                if raw_t.startswith(("http://", "https://", "mailto:", "#")):
                    continue
                tgt = raw_t.split("#", 1)[0].strip()
                if tgt and not (fp.parent / tgt).exists():
                    print(f"[FAIL] Gate B27: {rel}:{lineno} broken relative link '{tgt}'", file=sys.stderr)
                    ok = False
            if "~/.gemini/antigravity/mcp_config.json" in line and not legacy_agy_qualifiers.search(line):
                print(f"[FAIL] Gate B27: {rel}:{lineno} cites legacy ~/.gemini/antigravity/mcp_config.json without legacy/cleanup context", file=sys.stderr)
                ok = False

        for bad_tok in forbidden_tokens:
            if bad_tok in txt:
                print(f"[FAIL] Gate B27: stale/forbidden token '{bad_tok}' found in {rel}", file=sys.stderr)
                ok = False
        for shy_id in sorted(set(re.findall(r"\bshytokryto_[a-z0-9_]+\b", txt))):
            if shy_id not in allowed_shy_ids:
                print(f"[FAIL] Gate B27: unknown identifier '{shy_id}' in {rel}", file=sys.stderr)
                ok = False

    with tempfile.TemporaryDirectory(prefix="shytokryto_site_gate_") as sdir:
        r_site = subprocess.run(
            [sys.executable, str(ROOT / "scripts" / "build_site.py"), "--out", sdir],
            capture_output=True,
            text=True,
            timeout=20,
        )
        site_out = pathlib.Path(sdir)
        if r_site.returncode != 0 or not (site_out / "index.html").is_file() or (site_out / "AGENTS.md").exists():
            print(f"[FAIL] Gate B27: build_site.py must output index.html and exclude site/AGENTS.md:\n{r_site.stdout}{r_site.stderr}", file=sys.stderr)
            ok = False

    lic_path = ROOT / "LICENSE"
    if not lic_path.is_file() or "PolyForm Strict License 1.0.0" not in lic_path.read_text(encoding="utf-8"):
        print("[FAIL] Gate B27: LICENSE missing or does not contain PolyForm Strict License 1.0.0", file=sys.stderr)
        ok = False
    build_src = (ROOT / "scripts" / "build.py").read_text(encoding="utf-8")
    if '(ROOT / "LICENSE")' not in build_src or 'res_dir / "LICENSE"' not in build_src:
        print("[FAIL] Gate B27: scripts/build.py must bundle LICENSE into res_dir / 'LICENSE'", file=sys.stderr)
        ok = False
    for doc_rel in ("docs/00-how-to-use.md", "docs/en/00-how-to-use.md"):
        if "PolyForm Strict 1.0.0" not in (ROOT / doc_rel).read_text(encoding="utf-8"):
            print(f"[FAIL] Gate B27: {doc_rel} missing PolyForm Strict 1.0.0 license section", file=sys.stderr)
            ok = False
    spdx_targets = sorted(
        [
            *ROOT.glob("macos/Sources/*.swift"),
            *ROOT.glob("cli/*.py"),
            *ROOT.glob("vps/*.py"),
            *ROOT.glob("vps/*.sh"),
            *ROOT.glob("scripts/*.py"),
            *ROOT.glob("scripts/*.sh"),
            *ROOT.glob("macos/daemons/*.sh"),
            ROOT / "install.sh",
        ]
    )
    if len(spdx_targets) < 36:
        print(f"[FAIL] Gate B27: expected >=36 SPDX source targets, found {len(spdx_targets)}", file=sys.stderr)
        ok = False
    for src_fp in spdx_targets:
        head = "\n".join(src_fp.read_text(encoding="utf-8").splitlines()[:5])
        if "SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0" not in head:
            print(f"[FAIL] Gate B27: missing SPDX header in {src_fp.relative_to(ROOT)}", file=sys.stderr)
            ok = False

    if ok:
        print(f"[OK] Agent prose & license gates passed ({len(prose_budgets)} instruction files + {len(spdx_targets)} SPDX headers)")
    return ok


def run_all() -> bool:
    ok = check_python_syntax_and_ruff()
    if not check_shellcheck():
        ok = False
    if not check_docs():
        ok = False
    if not check_agent_prose_gates():
        ok = False
    if not run_sandbox_cli_and_rules_gates():
        ok = False
    return ok


if __name__ == "__main__":
    raise SystemExit(0 if run_all() else 1)
