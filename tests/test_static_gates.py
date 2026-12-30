#!/usr/bin/env python3
"""Static Swift, Python, Daemon, Caddy, UI, and protocol safety regression gates."""

from __future__ import annotations

import ast
import re
import sys

from _helpers import (
    APPLY_SRC,
    CLI_SRC,
    CLASHMI_LOGO_PNG,
    DAEMONS_DIR,
    DIAG_SRC,
    DOCS_DIR,
    RABBITHOLE_LOGO_PNG,
    ROOT,
    RULES_SYNC_SRC,
    SETUP_VPS_SRC,
    SUBGEN_SRC,
    load_subgen_module,
    read_all_swift_text,
    read_combined_vps_python_sources,
    read_swift_sources,
)


def run_batch2_invariants(swift_srcs: dict[str, str] | None = None) -> bool:
    """Validate Batch 2 assets, minimum window widths, and SSH multiplexing invariants."""
    ok = True
    srcs = swift_srcs if swift_srcs is not None else read_swift_sources()
    all_swift = read_all_swift_text(srcs)
    cli_combined = read_combined_vps_python_sources()

    for asset_name, asset_path in (
        ("clashmi-logo.png", CLASHMI_LOGO_PNG),
        ("rabbithole-logo.png", RABBITHOLE_LOGO_PNG),
    ):
        if not asset_path.exists():
            print(f"[FAIL] Missing QR client logo asset: macos/Assets/{asset_name}", file=sys.stderr)
            ok = False

    app_swift = srcs.get("ShytokrytoApp.swift", "")
    if "minWidth: 960" not in app_swift or "minOuter = NSSize(width: 960, height: 820)" not in app_swift:
        print("[FAIL] ShytokrytoApp.swift must enforce minWidth: 960 and 960x820 minOuter", file=sys.stderr)
        ok = False

    if "width: 960, height: 820" not in all_swift:
        print("[FAIL] --self-test-ui in Swift sources must verify >= 960x820 window size", file=sys.stderr)
        ok = False

    if "sshSerialQueue" not in all_swift or "ControlMaster=auto" not in all_swift:
        print("[FAIL] Swift VPS layer must serialize SSH via sshSerialQueue and ControlMaster=auto", file=sys.stderr)
        ok = False

    common_src = (ROOT / "cli" / "_common.py").read_text(encoding="utf-8") if (ROOT / "cli" / "_common.py").exists() else ""
    diag_raw = DIAG_SRC.read_text(encoding="utf-8") if DIAG_SRC.exists() else ""
    for py_label, py_src in (
        ("cli/shytokryto.py+_common.py", cli_combined),
        ("cli/diag.py+_common.py", diag_raw + "\n" + common_src),
    ):
        if "ControlMaster=auto" not in py_src:
            print(f"[FAIL] {py_label} must use ControlMaster=auto SSH multiplexing", file=sys.stderr)
            ok = False
    if "_ssh_mux_opts" not in diag_raw or "_append_ssh_key_if_exists" not in diag_raw:
        print("[FAIL] cli/diag.py must delegate SSH mux and local identity flags to _common.py", file=sys.stderr)
        ok = False

    if ok:
        print("[OK] Batch 2/3 static invariants passed (logos, minSize 960x820, SSH ControlMaster mux)")
    return ok


def run_gate_a_static_invariants(swift_srcs: dict[str, str] | None = None) -> bool:
    """Gate A: Static Swift & Python safety, AST, SSH identity, and forbidden-API invariants."""
    ok = True
    srcs = swift_srcs if swift_srcs is not None else read_swift_sources()
    all_swift = read_all_swift_text(srcs)
    cli_combined = read_combined_vps_python_sources()
    shytokryto_app_src = srcs.get("ShytokrytoApp.swift", "")
    browser_srv_src = srcs.get("BrowserTestServer.swift", "")
    diag_src = DIAG_SRC.read_text(encoding="utf-8", errors="ignore") if DIAG_SRC.exists() else ""

    if "signal(SIGPIPE, SIG_IGN)" not in shytokryto_app_src:
        print("[FAIL] Regression gate: signal(SIGPIPE, SIG_IGN) missing in ShytokrytoApp.swift", file=sys.stderr)
        ok = False
    if "SO_NOSIGPIPE" not in browser_srv_src:
        print("[FAIL] Regression gate: SO_NOSIGPIPE missing in BrowserTestServer.swift", file=sys.stderr)
        ok = False
    if "clashmi://install-config?url=" not in all_swift:
        print("[FAIL] Regression gate: clashmi://install-config?url= missing in Swift sources", file=sys.stderr)
        ok = False
    cli_py_only = CLI_SRC.read_text(encoding="utf-8") if CLI_SRC.exists() else ""
    if "_VPS_TELEMETRY_PY" not in cli_combined or "_VPS_TELEMETRY_PY" not in cli_py_only.split("def cmd_bg_check", 1)[-1]:
        print("[FAIL] Regression gate: cmd_bg_check does not refresh VPS telemetry via _VPS_TELEMETRY_PY", file=sys.stderr)
        ok = False

    for sym, fname, src_txt in (
        ("panelTunnelGeneration", "Swift", all_swift),
        ("cleanOtherMacsProfilesOnVPS", "Swift", all_swift),
        ("rotateVpsAccessKeys", "Swift", all_swift),
        ("EngineLockStep", "Swift", all_swift),
        ("resetThisMacConfiguration", "Swift", all_swift),
        ("brew unpin", "Swift", all_swift),
        ("clean-other-macs", "cli/shytokryto.py", cli_combined),
        ("rotate-keys", "cli/shytokryto.py", cli_combined),
        ('"uninstall"', "cli/shytokryto.py", cli_combined),
        ('"unpin"', "cli/shytokryto.py", cli_combined),
    ):
        if sym not in src_txt:
            print(f"[FAIL] Regression gate A: missing '{sym}' in {fname}", file=sys.stderr)
            ok = False

    vps_mon_src = srcs.get("VPSMonitor.swift", "")
    telem_m = re.search(r'telemetryPythonCollector\s*=\s*#"""\n(.*?)\n"""#', vps_mon_src, re.S)
    telem_py = telem_m.group(1) if telem_m else ""
    if not telem_py:
        print("[FAIL] Regression gate: telemetryPythonCollector missing in VPSMonitor.swift", file=sys.stderr)
        ok = False
    else:
        for m in re.finditer(r'#"""\n(.*?)\n"""#', vps_mon_src, re.S):
            body = m.group(1)
            cm = re.search(r"/usr/bin/python3 -c '\n?(.*?)\n?'", body, re.S)
            py_src = cm.group(1) if cm else body
            py_src = (
                py_src
                .replace("__ENABLED__", "True")
                .replace("__DAYS__", "3")
                .replace("__FORCE_RESET__", "False")
                .replace("__REMOTE_PORT__", "33489")
                .replace("__CLEAN_ONLY__", "False")
                .replace("__USES_CUSTOM_SNI__", "True")
                .replace("\\x27", "'")
            )
            if py_src.strip().startswith("_collect_telemetry("):
                py_src = "res = {}\n" + telem_py + "\n" + py_src
            elif "_collect_telemetry" in py_src and "def _collect_telemetry" not in py_src:
                py_src = py_src + "\n" + telem_py + "\n"
            try:
                ast.parse(py_src)
            except SyntaxError as exc:
                ln = vps_mon_src[:m.start()].count("\n") + 1
                print(f"[FAIL] Regression gate (VPSMonitor.swift:{ln}): embedded Python SyntaxError: {exc}", file=sys.stderr)
                ok = False

    pull_p1 = re.search(r'let remotePy = #"""\n(.*?)\n"""#', vps_mon_src, re.S)
    pull_p2 = re.search(r'telemetryPythonCollector \+ "\\n" \+ #"""\n(.*?)\n"""#', vps_mon_src, re.S)
    upd_body_m = re.search(r'let updatePyBody = #"""\n(.*?)\n"""#', vps_mon_src, re.S)
    if not pull_p1 or not pull_p2 or not upd_body_m:
        print("[FAIL] Regression gate: remotePy or updatePyBody missing raw #\"\"\" delimiters in VPSMonitor.swift", file=sys.stderr)
        ok = False
    else:
        for label_py, full_py in (
            ("pullKeysFromVPS", pull_p1.group(1) + "\n" + telem_py + "\n" + pull_p2.group(1)),
            (
                "updateServerStackOnVPS",
                upd_body_m.group(1).replace("__CLEAN_ONLY__", "False").replace("__USES_CUSTOM_SNI__", "True")
                + "\n" + telem_py + "\n_collect_telemetry(res, check_remote_releases=True)\nprint(json.dumps(res))\n",
            ),
        ):
            try:
                ast.parse(full_py)
            except SyntaxError as exc:
                print(f"[FAIL] Regression gate ({label_py}): concatenated Python SyntaxError: {exc}", file=sys.stderr)
                ok = False
        upd_body = upd_body_m.group(1)
        if (
            "--vacuum-time=1s" not in upd_body
            or "/var/log/caddy/*.log" not in upd_body
            or 'if not clean_only:\n        subprocess.run(["systemctl", "restart", "x-ui"]' not in upd_body
        ):
            print("[FAIL] Regression gate (updateServerStackOnVPS): cleanOnly must purge journald/files without restarting active tunnel daemons", file=sys.stderr)
            ok = False
        if "IdentityAgent=none" not in vps_mon_src or "IdentitiesOnly=yes" not in vps_mon_src:
            print("[FAIL] Regression gate (VPSMonitor.swift): must enforce IdentityAgent=none and IdentitiesOnly=yes", file=sys.stderr)
            ok = False

    vps_ops_path = ROOT / "vps" / "vps_ops.py"
    if vps_ops_path.exists():
        import importlib.util
        vo_spec = importlib.util.spec_from_file_location("shytokryto_vps_ops_ast", str(vps_ops_path))
        vo_mod = importlib.util.module_from_spec(vo_spec)
        vo_spec.loader.exec_module(vo_mod)
        for vname in ("VPS_TELEMETRY_PY", "VPS_PUSH_REMOTE_PY"):
            try:
                ast.parse(getattr(vo_mod, vname))
            except SyntaxError as exc:
                print(f"[FAIL] Regression gate (vps/vps_ops.py:{vname}): embedded Python SyntaxError: {exc}", file=sys.stderr)
                ok = False

    if '"clean-logs"' not in cli_combined or "--vacuum-time=1s" not in cli_combined:
        print("[FAIL] Regression gate (cli): missing vps clean-logs command or zero-downtime journald purge", file=sys.stderr)
        ok = False
    if "formulae.brew.sh" not in cli_combined or "HOMEBREW_API_AUTO_UPDATE_SECS" not in cli_combined or '[brew, "update"]' not in cli_combined:
        print("[FAIL] Regression gate (cli): missing Homebrew API refresh (formulae.brew.sh / HOMEBREW_API_AUTO_UPDATE_SECS / brew update)", file=sys.stderr)
        ok = False
    if "checkDependencyUpdates(silent: true, force: true)" not in all_swift:
        print("[FAIL] Regression gate (Swift): updateDependencyInApp must force dep update refresh (checkDependencyUpdates(silent: true, force: true))", file=sys.stderr)
        ok = False
    common_txt = (ROOT / "cli" / "_common.py").read_text(encoding="utf-8", errors="ignore") if (ROOT / "cli" / "_common.py").exists() else ""
    for py_rel, py_body in (("cli", cli_combined), ("cli/diag.py+_common.py", diag_src + "\n" + common_txt)):
        if "IdentityAgent=none" not in py_body or "IdentitiesOnly=yes" not in py_body:
            print(f"[FAIL] Regression gate ({py_rel}): must enforce IdentityAgent=none and IdentitiesOnly=yes", file=sys.stderr)
            ok = False

    forbidden_swift_patterns = (
        ("ProgressView(", "Tahoe-faulting SwiftUI ProgressView() — use SmallSpinnerView instead"),
        ("SterileMockWindowCanvas", "removed synthetic screenshot canvas SterileMockWindowCanvas"),
        ("applyPreset", "removed unrequested applyPreset helper"),
        ("Быстрый пресет", "removed unrequested Быстрый пресет UI"),
        ("clashmi://import?", "legacy broken clashmi://import? scheme"),
        ("1Password", "removed 1Password SSH agent dependency — use local key files only"),
        ("2bua8c4s2c", "removed 1Password SSH agent socket path — use local key files only"),
        ("uses1Password", "removed legacy uses1Password flag"),
    )
    for sname, sbody in srcs.items():
        if re.search(r"\.fileHandleForWriting\.write\((?!contentsOf:)", sbody):
            print(f"[FAIL] Regression gate ({sname}): found unsafe ObjC-throwing .fileHandleForWriting.write(_:)", file=sys.stderr)
            ok = False
        for needle, desc in forbidden_swift_patterns:
            if needle in sbody:
                print(f"[FAIL] Regression gate ({sname}): found {desc}", file=sys.stderr)
                ok = False

    return ok


def run_batch_static_gates(swift_srcs: dict[str, str] | None = None, mod=None) -> bool:
    """Static parity invariants across B4–B24 (Swift, CLI, Daemons, Caddy, Docs)."""
    ok = True
    srcs = swift_srcs if swift_srcs is not None else read_swift_sources()
    all_swift = read_all_swift_text(srcs)
    if mod is None and SUBGEN_SRC.exists():
        mod = load_subgen_module("shytokryto_subgen_static")

    cfg_txt = srcs.get("ConfigStore.swift", "")
    mb_txt = all_swift
    ccw_txt = all_swift
    vps_txt = all_swift
    app_txt = srcs.get("ShytokrytoApp.swift", "")
    docs_reader_txt = srcs.get("DocsReader.swift", "")
    vault_txt = srcs.get("SecretsVault.swift", "")
    upd_txt = srcs.get("AppUpdater.swift", "")

    cli_txt = read_combined_vps_python_sources()
    diag_txt = DIAG_SRC.read_text(encoding="utf-8") if DIAG_SRC.exists() else ""
    rules_sync_txt = RULES_SYNC_SRC.read_text(encoding="utf-8") if RULES_SYNC_SRC.exists() else ""
    apply_txt = APPLY_SRC.read_text(encoding="utf-8") if APPLY_SRC.exists() else ""
    subgen_txt = SUBGEN_SRC.read_text(encoding="utf-8") if SUBGEN_SRC.exists() else ""
    setup_vps_txt = SETUP_VPS_SRC.read_text(encoding="utf-8") if SETUP_VPS_SRC.exists() else ""
    ks_txt = (DAEMONS_DIR / "shytokryto-killswitch.sh").read_text(encoding="utf-8") if (DAEMONS_DIR / "shytokryto-killswitch.sh").exists() else ""
    cored_txt = (DAEMONS_DIR / "shytokryto-cored.sh").read_text(encoding="utf-8") if (DAEMONS_DIR / "shytokryto-cored.sh").exists() else ""
    build_py_txt = (ROOT / "scripts" / "build.py").read_text(encoding="utf-8")
    inst_sh_txt = (ROOT / "scripts" / "install.sh").read_text(encoding="utf-8") if (ROOT / "scripts" / "install.sh").exists() else ""
    assets_prompts = "\n".join(
        p.read_text(encoding="utf-8")
        for p in sorted((ROOT / "macos" / "Assets").glob("ai-prompt-*.md"))
    )
    prompt_corpus = all_swift + "\n" + assets_prompts

    # B4 / B16 Caddy UA guard, 3h update interval & System Rules UI tokens
    for ua_file_name, ua_txt in (("setup-vps.sh", setup_vps_txt), ("Swift/VPS", vps_txt), ("CLI/vps_ops", cli_txt)):
        if "@sb_ua_wrong" not in ua_txt:
            print(f"[FAIL] Regression gate B4: missing @sb_ua_wrong Caddy UA guard in {ua_file_name}", file=sys.stderr)
            ok = False
        has_3h = ('profile-update-interval "3"' in ua_txt) or ('profile-update-interval \\"3\\"' in ua_txt)
        if (
            "@sb_ios" not in ua_txt
            or "sing-box-ios.json" not in ua_txt
            or "route @sb_ios" not in ua_txt
            or "try_files {re.sbios.1}/sing-box-ios.json" not in ua_txt
            or "@mh_ios" not in ua_txt
            or "mihomo-ios.yaml" not in ua_txt
            or "route @mh_ios" not in ua_txt
            or "try_files {re.mhios.1}/mihomo-ios.yaml" not in ua_txt
            or not has_3h
        ):
            print(f"[FAIL] Regression gate B16: missing @sb_ios/@mh_ios route/try_files or 3h update interval in {ua_file_name}", file=sys.stderr)
            ok = False
    if 'profile-update-interval "1"' in setup_vps_txt or 'profile-update-interval "24"' in setup_vps_txt:
        print('[FAIL] Regression gate B16: vps/setup-vps.sh must not keep profile-update-interval "1" or "24"', file=sys.stderr)
        ok = False
    if "file {re.sbios.1}" in setup_vps_txt:
        print("[FAIL] Regression gate B16: vps/setup-vps.sh must not put file {re.sbios.1} inside @sb_ios matcher", file=sys.stderr)
        ok = False
    for req_ui_tok in (
        'Picker(model.tr("Настраиваемые правила"',
        'Picker(model.tr("Системные правила"',
        "case system",
        "systemTabContent",
    ):
        if req_ui_tok not in ccw_txt:
            print(f"[FAIL] Regression gate B16: Swift UI missing System Rules token '{req_ui_tok}'", file=sys.stderr)
            ok = False
    if "systemBadgeColor" in ccw_txt:
        print("[FAIL] Regression gate B16: Swift UI must keep system rule pill text neutral (no systemBadgeColor)", file=sys.stderr)
        ok = False

    # B9b static: 3x-ui 3.12+ client_inbounds + flow_override & CLI flags
    for xui_name, xui_txt in (("setup-vps.sh", setup_vps_txt), ("Swift/VPS", vps_txt), ("CLI/vps_ops", cli_txt)):
        if "client_inbounds" not in xui_txt or "flow_override" not in xui_txt:
            print(f"[FAIL] Regression gate B9b: missing 3x-ui client_inbounds/flow_override sync in {xui_name}", file=sys.stderr)
            ok = False
    if vps_txt.count('"shytokryto-fallback-vision"') < 2:
        print("[FAIL] Regression gate B9b: Swift VPS layer must guard shytokryto-fallback-vision across inbound discovery", file=sys.stderr)
        ok = False
    if "internalSelectors" not in mb_txt:
        print("[FAIL] Regression gate B9b: Swift state must exclude internalSelectors (VPS / Auto->VPS / Manual->VPS) from categoryGroups", file=sys.stderr)
        ok = False
    for cli_tok in ("sni-fallback", "forbid-direct-ru", "forbid-direct-by", "forbid-direct-az"):
        if cli_tok not in cli_txt:
            print(f"[FAIL] Regression gate B9b: CLI command/setting '{cli_tok}' missing from cli", file=sys.stderr)
            ok = False

    # B5: UI stability & cosmos naming
    if "struct NativeTahoeSwitch: View" not in ccw_txt or "struct NativeTahoeSwitch: NSViewRepresentable" in ccw_txt or "sw.cell" in ccw_txt:
        print("[FAIL] Regression gate B5: NativeTahoeSwitch must be pure SwiftUI View without NSSwitch/sw.cell", file=sys.stderr)
        ok = False
    if "struct ProfileIdenticonView: View" not in ccw_txt or "MacUserAvatarProvider" in ccw_txt:
        print("[FAIL] Regression gate B5: ProfileIdenticonView missing or legacy MacUserAvatarProvider still present", file=sys.stderr)
        ok = False
    if "shortCosmosNamesRu" not in cfg_txt or "shortRiverNames" in all_swift:
        print("[FAIL] Regression gate B5: Cosmos auto-names missing or river names still present in Swift", file=sys.stderr)
        ok = False
    if "_COSMOS_NAMES_RU" not in cli_txt or "_RIVER_NAMES" in cli_txt:
        print("[FAIL] Regression gate B5: Cosmos auto-names missing or river names still present in CLI", file=sys.stderr)
        ok = False
    if "--refresh-all-subs" not in subgen_txt:
        print("[FAIL] Regression gate B5: --refresh-all-subs missing from shytokryto-subgen.py", file=sys.stderr)
        ok = False
    rules_tb_m = re.search(
        r"if holder\.section == \.rules && authLock\.isUnlocked \{(.*?)(?:\n\s*let selRuleProf =|\n\s*if holder\.section == \.profileParams)",
        ccw_txt,
        re.DOTALL,
    )
    if not rules_tb_m or ".pickerStyle(.inline)" not in rules_tb_m.group(1) or "ToolbarSpacer" in rules_tb_m.group(1):
        print("[FAIL] Regression gate B5: .rules toolbar must use .pickerStyle(.inline) without ToolbarSpacer", file=sys.stderr)
        ok = False
    for doc_rel, bad_phrase in [("docs/00-how-to-use.md", "имя реки"), ("docs/en/00-how-to-use.md", "river names")]:
        dp = ROOT / doc_rel
        if dp.exists() and bad_phrase in dp.read_text(encoding="utf-8").lower():
            print(f"[FAIL] Regression gate B5: outdated '{bad_phrase}' present in {doc_rel}", file=sys.stderr)
            ok = False

    # B6: UI/tunnel/anti-flap/QUIC-reject
    switch_m = re.search(r"struct NativeTahoeSwitch: View \{(.*?)\n\}", ccw_txt, re.DOTALL)
    if not switch_m or ".controlSize(" not in switch_m.group(1) or "var controlSize: NSControl.ControlSize = .mini" not in switch_m.group(1):
        print("[FAIL] Regression gate B6: NativeTahoeSwitch must default to .mini and apply .controlSize(swiftControlSize)", file=sys.stderr)
        ok = False
    info_btn_m = re.search(r"struct PeelInfoButton: View \{(.*?)\n\}", ccw_txt, re.DOTALL)
    route_row_m = re.search(r"(?:private )?struct RoutePickerRow: View \{(.*?)\n\}", ccw_txt, re.DOTALL)
    if not info_btn_m or ".pointerStyle(" in info_btn_m.group(1) or not route_row_m or ".pointerStyle(" in route_row_m.group(1):
        print("[FAIL] Regression gate B6: PeelInfoButton and RoutePickerRow must not use .pointerStyle(", file=sys.stderr)
        ok = False
    glass_m = re.search(r"(?:private )?struct SidebarLiquidGlassButtonStyle: ButtonStyle \{(.*?)\n\}", ccw_txt, re.DOTALL)
    if not glass_m or ".scaleEffect(" in glass_m.group(1):
        print("[FAIL] Regression gate B6: SidebarLiquidGlassButtonStyle must not use .scaleEffect(", file=sys.stderr)
        ok = False
    tunnel_m = re.search(r"func open3xuiPanelViaSshTunnel\(.*?\n    \}", vps_txt, re.DOTALL)
    if not tunnel_m or "ControlMaster=no" not in tunnel_m.group(0):
        print("[FAIL] Regression gate B6: open3xuiPanelViaSshTunnel must use ControlMaster=no", file=sys.stderr)
        ok = False
    agents_md = ROOT / "AGENTS.md"
    agents_txt = agents_md.read_text(encoding="utf-8") if agents_md.exists() else ""
    ya_targets = [
        ("Swift", all_swift),
        ("shytokryto.py", cli_txt),
        ("shytokryto-subgen.py", subgen_txt),
        ("AGENTS.md", agents_txt),
    ] + [(str(p.relative_to(ROOT)), p.read_text(encoding="utf-8")) for p in sorted(DOCS_DIR.rglob("*.md"))]
    for tname, tbody in ya_targets:
        if "http://ya.ru" in tbody:
            print(f"[FAIL] Regression gate B6: insecure http://ya.ru probe still present in {tname} (use https://ya.ru)", file=sys.stderr)
            ok = False
    for stale_cli in ("sub toggle", "--dry-run"):
        if stale_cli in prompt_corpus:
            print(f"[FAIL] Regression gate B6: stale CLI flag '{stale_cli}' present in Swift/prompt corpus", file=sys.stderr)
            ok = False
    if "AND,((NETWORK,udp),(DST-PORT,443)),REJECT" not in subgen_txt:
        print("[FAIL] Regression gate B6: Mihomo HTTP/3 QUIC reject rule missing from shytokryto-subgen.py", file=sys.stderr)
        ok = False

    # B7
    if "X-CSRF-Token" not in vps_txt or "panel/api/inbounds/list" not in vps_txt:
        print("[FAIL] Regression gate B7: 3x-ui 3.12+ CSRF Auto-SSO handshake missing in Swift", file=sys.stderr)
        ok = False
    prov_m = re.search(r"func provisionOrUpdateDomainOnVPS\(.*?\n    \}", vps_txt, re.DOTALL)
    if not prov_m or "timeout: 240" not in prov_m.group(0):
        print("[FAIL] Regression gate B7: provisionOrUpdateDomainOnVPS must use timeout: 240 for fresh VPS installs", file=sys.stderr)
        ok = False
    if ".defaultLaunchBehavior(.suppressed)" not in app_txt or "openWindowOnLaunch: Bool = false" not in cfg_txt:
        print("[FAIL] Regression gate B7: quiet launch (.defaultLaunchBehavior(.suppressed) / openWindowOnLaunch = false) missing", file=sys.stderr)
        ok = False
    if "ensureOfflineRulesBootstrapped()" not in cfg_txt:
        print("[FAIL] Regression gate B7: clean-Mac offline rules bootstrap missing in ConfigStore.swift", file=sys.stderr)
        ok = False

    # B8
    if "HTTPCookieStorage()" in vps_txt:
        print("[FAIL] Regression gate B8: standalone HTTPCookieStorage() breaks URLSession ephemeral SSO in Swift", file=sys.stderr)
        ok = False
    if all_swift.count(".id(colorScheme)") < 3 or ".id(colorScheme)" not in docs_reader_txt:
        print("[FAIL] Regression gate B8: .id(colorScheme) missing on .glassEffect views in Swift / DocsReader.swift", file=sys.stderr)
        ok = False
    if 'title: model.tr("Язык интерфейса", "Interface Language")' in ccw_txt:
        print("[FAIL] Regression gate B8: duplicate Interface Language CardRow still present in Settings Section 1A", file=sys.stderr)
        ok = False
    if "clientInstanceId" not in vault_txt or "clientInstanceId" not in vps_txt or "clientInstanceId" not in cli_txt:
        print("[FAIL] Regression gate B8: per-Mac clientInstanceId isolation missing", file=sys.stderr)
        ok = False
    if '"--merge-stdin", "/etc/shytokryto/subgen.json"' in vps_txt or '"--merge-stdin", "/etc/shytokryto/subgen.json"' in cli_txt:
        print("[FAIL] Regression gate B8: legacy --merge-stdin overwrite of shared /etc/shytokryto/subgen.json still present", file=sys.stderr)
        ok = False
    if "VOIP_REAL_IP_DOMAINS" not in subgen_txt or "VOIP_STUN_REGEX" not in subgen_txt:
        print("[FAIL] Regression gate B8: Real-IP VoIP / STUN rules missing from shytokryto-subgen.py", file=sys.stderr)
        ok = False
    if "check_doh_wire_resolvers" not in diag_txt or "voip_world" not in diag_txt:
        print("[FAIL] Regression gate B8: RFC 8484 DoH or VoIP STUN checks missing from diag.py", file=sys.stderr)
        ok = False
    if ".padding(.leading, 4)" not in ccw_txt or "struct SectionFooterText" not in ccw_txt:
        print("[FAIL] Regression gate B8: SectionHeaderText / SectionFooterText +4pt alignment missing in Swift", file=sys.stderr)
        ok = False

    # B9b
    if "dir_ru_redundancy" not in diag_txt or "vps_backup_transports" not in diag_txt or "172.19.0.2" not in diag_txt:
        print("[FAIL] Regression gate B9: pre-flight diag checks (dir_ru_redundancy / vps_backup_transports / 172.19.0.2) missing in diag.py", file=sys.stderr)
        ok = False
    if mod is not None and "gvt1.com" in (getattr(mod, "VOIP_REAL_IP_DOMAINS", ()) or ()):
        print("[FAIL] Regression gate B9: gvt1.com must not be in VOIP_REAL_IP_DOMAINS", file=sys.stderr)
        ok = False
    for nolog_name, nolog_txt in (("setup-vps.sh", setup_vps_txt), ("Swift", vps_txt), ("CLI/vps_ops", cli_txt)):
        if "hysteria-server.service.d" not in nolog_txt or "StandardOutput=null" not in nolog_txt:
            print(f"[FAIL] Regression gate B9: Hysteria2 No-Logs drop-in missing from {nolog_name}", file=sys.stderr)
            ok = False
    if '".mrs"' not in cli_txt or 'pathExtension == "mrs"' not in vps_txt:
        print("[FAIL] Regression gate B9: compiled .mrs upload missing from vps sync", file=sys.stderr)
        ok = False

    # B10b
    for req_dom in ("91.105.192.0/23", "ess.apple.com", "calls.vk.com", "Звонки Авто", "endpoint-independent-nat"):
        if req_dom not in subgen_txt:
            print(f"[FAIL] Regression gate B10: missing '{req_dom}' in shytokryto-subgen.py", file=sys.stderr)
            ok = False
    for fname, ftxt in (("ConfigStore.swift", cfg_txt), ("Swift", mb_txt), ("diag.py", diag_txt)):
        if "Звонки Авто" not in ftxt:
            print(f"[FAIL] Regression gate B10: missing 'Звонки Авто' in {fname}", file=sys.stderr)
            ok = False

    # B11
    if "CITIZENLAB_BLOCKED_CATEGORIES" not in rules_sync_txt or "304" not in rules_sync_txt:
        print("[FAIL] Regression gate B11: rules_sync.py missing CITIZENLAB_BLOCKED_CATEGORIES or HTTP 304 preservation", file=sys.stderr)
        ok = False
    if "_same_bytes" not in apply_txt or "active_unchanged" not in apply_txt:
        print("[FAIL] Regression gate B11: apply.py missing byte-diff guard before daemon reload", file=sys.stderr)
        ok = False
    if "/bin/zsh" not in ks_txt or "RUNNING" not in ks_txt or "\n    while read -r -t 0.05" in ks_txt:
        print("[FAIL] Regression gate B11: shytokryto-killswitch.sh must use bounded /bin/zsh FIFO drain and UP+RUNNING check", file=sys.stderr)
        ok = False
    for fname, ftxt in (("CLI/vps_ops", cli_txt), ("Swift", vps_txt)):
        if "hysteria" not in ftxt or "0o640" not in ftxt:
            print(f"[FAIL] Regression gate B11: missing root:hysteria 0640 preservation on rotate-keys in {fname}", file=sys.stderr)
            ok = False
    if "push_notify" not in diag_txt or "g.whatsapp.net" not in diag_txt:
        print("[FAIL] Regression gate B11: diag.py missing push_notify or WhatsApp g.whatsapp.net probes", file=sys.stderr)
        ok = False

    # B12 static
    if (
        "GEMINI_LIVE_DOMAINS" not in subgen_txt
        or "STATIC_MEDIA_CDN_DOMAINS" not in subgen_txt
        or "GOOGLE_PHOTOS_QUIC_DOMAINS" not in subgen_txt
        or "MOBILE_MEDIA_QUIC_DOMAINS" not in subgen_txt
        or "MI_HOME_DOMAINS" not in subgen_txt
    ):
        print("[FAIL] Regression gate B12: missing GEMINI_LIVE / STATIC_MEDIA_CDN / GOOGLE_PHOTOS_QUIC / MOBILE_MEDIA_QUIC / MI_HOME domain sets", file=sys.stderr)
        ok = False
    for sw_tok in (
        "robinfrontend-pa.googleapis.com", "photos.google.com", "ytimg.com", "ggpht.com",
        "static-cdn.jtvnw.net", "pbs.twimg.com", "cdn.discordapp.com", "i.scdn.co",
        "mzstatic.com", "cdninstagram.com", "maps.googleapis.com", "drive.google.com",
        "io.mi.com", "ot.io.mi.com", "in-addr.arpa", "Austria|Австри|",
    ):
        if sw_tok not in subgen_txt:
            print(f"[FAIL] Regression gate B12: missing '{sw_tok}' parity in shytokryto-subgen.py", file=sys.stderr)
            ok = False
    if "Austria|Австр|" in cfg_txt or "Austria|Австр|" in subgen_txt:
        print("[FAIL] Regression gate B12: buggy 'Austria|Австр|' regex still matches Australia", file=sys.stderr)
        ok = False
    idx_rk_vps = setup_vps_txt.find('"https+local://sky.rethinkdns.com/dns-query"')
    idx_cd_vps = setup_vps_txt.rfind('"https+local://p0.freedns.controld.com/p0"')
    if idx_rk_vps < 0 or idx_cd_vps < 0 or idx_rk_vps > idx_cd_vps:
        print("[FAIL] Regression gate B12: setup-vps.sh Xray DoH must keep RethinkDNS ahead of default fallback Control D", file=sys.stderr)
        ok = False
    for _meta_dom in (
        '"domain:instagram.com"', '"domain:cdninstagram.com"', '"domain:fbcdn.net"',
        '"domain:facebook.com"', '"domain:facebook.net"', '"domain:fb.com"', '"domain:fb.me"',
    ):
        if _meta_dom not in setup_vps_txt:
            print(f"[FAIL] Regression gate B12: setup-vps.sh Xray DoH missing Meta Control D routing ({_meta_dom})", file=sys.stderr)
            ok = False
    if "addr: 76.76.2.11:443" not in setup_vps_txt or "sni: p0.freedns.controld.com" not in setup_vps_txt or "addr: 172.67.70.254:443" in setup_vps_txt:
        print("[FAIL] Regression gate B12: setup-vps.sh Hysteria2 resolver must stay on Control D (76.76.2.11:443)", file=sys.stderr)
        ok = False
    for sync_name, sync_txt in (("Swift", vps_txt), ("CLI/vps_ops", cli_txt)):
        if (
            "sky.rethinkdns.com" not in sync_txt
            or "172.67.70.254" not in sync_txt
            or "xrayTemplateConfig" not in sync_txt
            or '"domain:instagram.com"' not in sync_txt
            or '"domain:cdninstagram.com"' not in sync_txt
            or '"domain:fbcdn.net"' not in sync_txt
            or '"domain:facebook.net"' not in sync_txt
            or '"domain:fb.com"' not in sync_txt
            or '"domain:fb.me"' not in sync_txt
        ):
            print(f"[FAIL] Regression gate B12: {sync_name} missing live VPS RethinkDNS + Meta Control D DoH migration", file=sys.stderr)
            ok = False
    if "SubgenSubscriptionSyncPayload" not in vps_txt or '"subUrlsById"' not in vps_txt:
        print("[FAIL] Regression gate B12: Swift must sync full subscription URLs via SubgenSubscriptionSyncPayload and subUrlsById", file=sys.stderr)
        ok = False
    if "VPN (БС) Авто" not in mb_txt or "whitelist_fallback" not in ccw_txt:
        print("[FAIL] Regression gate B12: Swift UI missing VPN (БС) Авто or whitelist_fallback parity", file=sys.stderr)
        ok = False
    if "VPN (БС) Авто" not in cli_txt or '"subUrlsById"' not in cli_txt:
        print("[FAIL] Regression gate B12: CLI missing VPN (БС) Авто or subUrlsById parity", file=sys.stderr)
        ok = False
    if (
        "/root/shytokryto-server-export.json" not in vps_txt
        or "/root/shytokryto-server-export.json" not in cli_txt
        or "let serverIp: String" not in vps_txt
        or '"serverIp"' not in cli_txt
        or "let uuid: String" not in vps_txt
        or '"uuid"' not in cli_txt
    ):
        print("[FAIL] Regression gate B12: Swift & CLI must include VPS fields in sync payload and fallback to /root/shytokryto-server-export.json", file=sys.stderr)
        ok = False
    if "66.22.192.0/18" not in subgen_txt or "66.22.192.0/18" not in diag_txt:
        print("[FAIL] Regression gate B12: missing Discord Voice 66.22.192.0/18 CIDR parity across subgen and diag.py", file=sys.stderr)
        ok = False
    if "--offline --public" not in setup_vps_txt or "stack: gvisor" not in diag_txt:
        print("[FAIL] Regression gate B12: setup-vps.sh must seed offline rules cleanly and diag.py must audit mobile stack: gvisor", file=sys.stderr)
        ok = False
    if "pf.shytokryto-killswitch.conf" not in inst_sh_txt:
        print("[FAIL] Regression gate B12: scripts/install.sh must check pf.shytokryto-killswitch.conf in DAEMONS_UP_TO_DATE", file=sys.stderr)
        ok = False
    if '"ks_off"' not in cli_txt or "TimeoutStartSec=300" not in cli_txt or "_sync_vault_from_runtime" not in cli_txt:
        print("[FAIL] Regression gate B12: cli missing ks_off action, TimeoutStartSec=300, or _sync_vault_from_runtime", file=sys.stderr)
        ok = False
    if '"--ios"' not in subgen_txt or "by-blocked" not in rules_sync_txt or ".ru" not in rules_sync_txt:
        print("[FAIL] Regression gate B12: shytokryto-subgen.py missing --ios flag or rules_sync.py missing .ru exclusion on CitizenLab", file=sys.stderr)
        ok = False

    # B13
    if "flushDnsNonce" not in cored_txt or "killall -HUP mDNSResponder" not in cored_txt:
        print("[FAIL] Regression gate B13: shytokryto-cored.sh must handle flushDnsNonce passwordless DNS flush", file=sys.stderr)
        ok = False
    if "_flush_dns_via_daemon" not in cli_txt or "flushDnsNonce" not in cli_txt:
        print("[FAIL] Regression gate B13: cli missing _flush_dns_via_daemon parity", file=sys.stderr)
        ok = False
    if (
        "canUseUserNotificationCenter" not in mb_txt
        or "onboardingPermissionsAllReady" not in mb_txt
        or "requestAllOnboardingPermissions" not in mb_txt
        or "flushDnsNonce" not in mb_txt
        or "beforeCtlBytes != afterCtlBytes" not in mb_txt
        or "forceReload" not in mb_txt
    ):
        print("[FAIL] Regression gate B13: Swift missing notification guard, onboarding permissions helper, flushDnsNonce, or byte-diff reload guard", file=sys.stderr)
        ok = False
    if (
        "onboardingMissingPermissionCount" not in ccw_txt
        or "requestAllOnboardingPermissions" not in ccw_txt
        or "sniDraftsHydrated" not in ccw_txt
        or "newDom != store.config.effectiveFallbackSni" not in ccw_txt
    ):
        print("[FAIL] Regression gate B13: Swift UI missing onboarding permissions checklist or VPS SNI hydration guard", file=sys.stderr)
        ok = False
    if "NSLocalNetworkUsageDescription" not in build_py_txt or "SHYTOKRYTO_CODESIGN_ID" not in build_py_txt:
        print("[FAIL] Regression gate B13: build.py must emit NSLocalNetworkUsageDescription and support SHYTOKRYTO_CODESIGN_ID", file=sys.stderr)
        ok = False

    # B14
    reboot_section = vps_txt.split("func safeRebootVPS", 1)[-1].split("func ensureSshConfigAlias", 1)[0] if "func safeRebootVPS" in vps_txt else ""
    if not reboot_section or "nc -z" in reboot_section or "recoverAfterVpsReboot" not in reboot_section or "existingLockId" not in vps_txt:
        print("[FAIL] Regression gate B14: safeRebootVPS must verify SSH/x-ui readiness (no nc -z), hand off existingLockId, and call recoverAfterVpsReboot", file=sys.stderr)
        ok = False
    if "var effectiveWdOn: Bool { pendingWdOn ?? !wdDisabled }" not in mb_txt or "flushActiveCoreConnectionsSync" not in mb_txt or "recoverAfterVpsReboot" not in mb_txt:
        print("[FAIL] Regression gate B14: Swift missing effectiveWdOn fix, flushActiveCoreConnectionsSync, or recoverAfterVpsReboot", file=sys.stderr)
        ok = False
    if "WAIT_SECS=1" not in ks_txt or "shytokryto-cored-child.pid" not in ks_txt:
        print("[FAIL] Regression gate B14: shytokryto-killswitch.sh must poll at 1s when FROZEN with live core PID", file=sys.stderr)
        ok = False
    if r"172\.19\.0\." not in cored_txt or "kick_killswitch" not in cored_txt:
        print("[FAIL] Regression gate B14: shytokryto-cored.sh must wait for 172.19.0. TUN before kick_killswitch", file=sys.stderr)
        ok = False
    apply_app_section = mb_txt.split("func applyAppearance()", 1)[-1].split("func setPresenceMode", 1)[0] if "func applyAppearance()" in mb_txt else ""
    if "StatusBar" not in apply_app_section or "w.appearance = nil" not in apply_app_section or "app.appearance = nil" not in apply_app_section:
        print("[FAIL] Regression gate B14: applyAppearance() must keep app.appearance = nil, skip StatusBar windows, and keep w.appearance = nil", file=sys.stderr)
        ok = False

    # B17 static (browsers, PF, SecretsVault, Menubar core guard)
    if (
        "QuicAllowed" not in mb_txt
        or "QuicAllowed" not in diag_txt
        or "QuicAllowed" not in cli_txt
        or "network.http.http3.enabled" not in mb_txt
        or "network.http.http3.enabled" not in diag_txt
    ):
        print("[FAIL] Regression gate B17: browser HTTP/3 QUIC disable policies missing in Swift/diag/cli", file=sys.stderr)
        ok = False
    if "isCoreVpsTransitNode" not in mb_txt or "curNotCore" not in mb_txt:
        print("[FAIL] Regression gate B17: Swift missing isCoreVpsTransitNode/curNotCore guard", file=sys.stderr)
        ok = False
    pf_conf_txt = (DAEMONS_DIR / "pf.shytokryto-killswitch.conf").read_text(encoding="utf-8") if (DAEMONS_DIR / "pf.shytokryto-killswitch.conf").exists() else ""
    if (
        "port { 53, 853 }" not in pf_conf_txt
        or "emit_offline_pf_rules" not in ks_txt
        or "/^[^[:space:]:]+:/" not in ks_txt
        or "00-shytokryto.conf" not in setup_vps_txt
        or "remoteSubTokensByProfileId" not in vault_txt
        or "flock(" not in vault_txt
    ):
        print("[FAIL] Regression gate B17: static daemon/VPS/SecretsVault invariant check failed", file=sys.stderr)
        ok = False

    # B18 static
    if (
        "var coreEngine: CoreEngine = .mihomo" not in cfg_txt
        or 'var transport: String = "tcp"' not in cfg_txt
        or '"core_engine": "mihomo"' not in diag_txt
        or '"transport": "tcp"' not in diag_txt
        or 'or "mihomo"' not in apply_txt
        or '"transport": "tcp"' not in setup_vps_txt
        or 'self.cfg.transport = "xhttp"' in vps_txt
    ):
        print("[FAIL] Regression gate B18: default coreEngine=mihomo / transport=tcp mismatch or forced xhttp found", file=sys.stderr)
        ok = False
    for _src_nm, _src_body in (
        ("subgen.py", subgen_txt),
        ("Swift", all_swift),
        ("CLI", cli_txt),
        ("diag.py", diag_txt),
    ):
        if "connectivitycheck.platform.hicloud.com/generate_204" in _src_body or "gstatic.com/generate_204" in _src_body:
            print(f"[FAIL] Regression gate B18: deprecated hicloud/gstatic probe URL still present in {_src_nm}", file=sys.stderr)
            ok = False
    if "http://captive.apple.com/hotspot-detect.html" not in subgen_txt or "http://captive.apple.com/hotspot-detect.html" not in cfg_txt or "http://captive.apple.com/hotspot-detect.html" not in mb_txt:
        print("[FAIL] Regression gate B18: captive.apple.com health probe missing in subgen/ConfigStore/MenubarApp", file=sys.stderr)
        ok = False
    for _c_nm, _c_txt in (("setup-vps.sh", setup_vps_txt), ("Swift", vps_txt), ("CLI/vps_ops", cli_txt)):
        if "sing-box(?:-ios)?\\\\.json" not in _c_txt and "sing-box(?:-ios)?\\.json" not in _c_txt:
            print(f"[FAIL] Regression gate B18: Caddy (?:-ios)? regex missing in {_c_nm}", file=sys.stderr)
            ok = False
    if "x-hwid" not in subgen_txt or "x-hwid" not in mb_txt or "hasTopLevelProxies" not in mb_txt or "summaryWarnReason" not in all_swift:
        print("[FAIL] Regression gate B18: Remnawave x-hwid / YAML proxies:-only counter / warning reason UI missing", file=sys.stderr)
        ok = False

    # B19 / B20 static
    for _imp_nm, _imp_txt in (("setup-vps.sh", setup_vps_txt), ("Swift", vps_txt), ("CLI/vps_ops", cli_txt)):
        if "shytokryto-titles.caddy" not in _imp_txt:
            print(f"[FAIL] Regression gate B19: shytokryto-titles.caddy import missing in {_imp_nm}", file=sys.stderr)
            ok = False
        if "Rabbit-?Hole/(?:iOS|iPadOS)" not in _imp_txt or "iPadOS|CFNetwork|Darwin" not in _imp_txt:
            print(f"[FAIL] Regression gate B20: missing broadened Rabbit-?Hole iOS/CFNetwork/Darwin @mh_ios matcher in {_imp_nm}", file=sys.stderr)
            ok = False
        _mh_wrong_blk = _imp_txt.split("@mh_ua_wrong {", 1)[1].split("}", 1)[0] if "@mh_ua_wrong {" in _imp_txt else ""
        if "Everywhere" in _mh_wrong_blk:
            print(f"[FAIL] Regression gate B20: @mh_ua_wrong in {_imp_nm} must not hijack Everywhere Proxy sing-box JSON", file=sys.stderr)
            ok = False

    for _zip_k in (
        '"current_id"', '"profile_patchs.json"', '"profile_patch_buildin_no_overwrite"',
        '"profile_patchs": []', '"delay_test_url"', '"ipv6": False',
        '"external-controller": "127.0.0.1:9090"', '"mixed-port": 7890',
        '"append_apple_push_rules": False', '"exclude_local_networks": lan_bypass',
        '"exclude_device_communication": True', '"exclude_cellular_services": True',
        '"exclude_apns": True', '"geo-rule-set"', '"overwrite": False', '"overwrite": True',
        '"172.16.0.0/15"', '"mips"', "1280",
    ):
        if _zip_k not in cfg_txt:
            print(f"[FAIL] Regression gate B19: Clash Mi .zip schema invariant '{_zip_k}' missing from ConfigStore.swift", file=sys.stderr)
            ok = False
    _cm_zip_sec = cfg_txt.split("func exportClashMiBackupZip", 1)[1].split("NSPasteboard", 1)[0]
    if '"OverWrite"' in _cm_zip_sec or '"172.16.0.0/12"' in _cm_zip_sec:
        print("[FAIL] Regression gate B19: Clash Mi .zip still contains OverWrite casing or uncarved 172.16.0.0/12", file=sys.stderr)
        ok = False

    for _rh_tok in ("rabbithole://add/", "func remoteSingBoxIosUrl"):
        if _rh_tok not in cfg_txt:
            print(f"[FAIL] Regression gate B20: '{_rh_tok}' missing from ConfigStore.swift", file=sys.stderr)
            ok = False
    if "stash://install-config" in cfg_txt or "case stash" in all_swift or "case .stash" in all_swift:
        print("[FAIL] Regression gate B20: deprecated Stash URL/case still present in Swift", file=sys.stderr)
        ok = False
    if not RABBITHOLE_LOGO_PNG.exists() or (ROOT / "macos/Assets/stash-logo.png").exists():
        print("[FAIL] Regression gate B20: macos/Assets/rabbithole-logo.png must exist and stash-logo.png must be removed", file=sys.stderr)
        ok = False
    if "func openDocs(" not in ccw_txt or 'holder.docsSelectedPageId = "03-mobile.md"' in ccw_txt:
        print("[FAIL] Regression gate B20: Swift must use openDocs(pageId:anchor:) without raw docsSelectedPageId assignments", file=sys.stderr)
        ok = False
    if "docsPendingAnchor" not in docs_reader_txt or "ScrollViewReader" not in docs_reader_txt:
        print("[FAIL] Regression gate B20: DocsReader.swift missing docsPendingAnchor or ScrollViewReader anchor support", file=sys.stderr)
        ok = False

    # B21 static
    for _hr_lbl, _hr_txt in (("setup-vps.sh", setup_vps_txt), ("Swift", vps_txt), ("CLI/vps_ops", cli_txt)):
        if "OnCalendar=hourly" not in _hr_txt or "72000" not in _hr_txt:
            print(f"[FAIL] Regression gate B21: {_hr_lbl} missing OnCalendar=hourly or 72000 daily rules guard", file=sys.stderr)
            ok = False
    if "10800" not in diag_txt or "10800" not in vps_txt or "10800" not in cli_txt:
        print("[FAIL] Regression gate B21: missing 10800 (3h) subgenStale threshold", file=sys.stderr)
        ok = False

    # B22 / B23 / B24 static
    _mb_bs_guard_blk = mb_txt.split('cat.now == "VPN (БС) Авто → VPS"', 1)[1].split("cat.now.hasPrefix(", 1)[0]
    if "!proxyAzIpLock && vpnAutoAlive" not in _mb_bs_guard_blk:
        print("[FAIL] Regression gate B22: MenubarApp VPN (БС) Авто → VPS fallback missing !proxyAzIpLock guard", file=sys.stderr)
        ok = False
    if (
        "func generateYaml(" in all_swift
        or "func writeYamlToDefaultPath(" in all_swift
        or "allRouteOptions" in all_swift
        or "builtInAzDomains" in all_swift
        or "generateMihomoYamlViaSubgen(" not in cfg_txt
        or "var alwaysShowQrCodes: Bool = false" not in cfg_txt
        or "struct StructuredSubtitleText: View" not in all_swift
        or "StructuredSubtitleText(text: sub" not in all_swift
        or "StructuredSubtitleText(text: message" not in all_swift
    ):
        print("[FAIL] Regression gate B22: ConfigStore single-source-of-truth / UI subtitle / QR toggle check failed", file=sys.stderr)
        ok = False
    if "21600" not in cli_txt or "21600.0" not in mb_txt:
        print("[FAIL] Regression gate B22: 6h (21600s) subscription auto-refresh missing in CLI or Swift", file=sys.stderr)
        ok = False
    if '"DOMAIN-SUFFIX,ad.mail.ru,REJECT" not in m_body' in diag_txt or "DOMAIN-SUFFIX,vk-apps.com," not in diag_txt or "packet-encoding: xudp" not in diag_txt or r"AND,\(\(OR," not in diag_txt:
        print("[FAIL] Regression gate B22: diag.py still requires obsolete ad.mail.ru REJECT or misses unified VK / xudp / WhatsApp OR check", file=sys.stderr)
        ok = False
    for _vps_src_nm, _vps_src_txt in (("setup-vps.sh", setup_vps_txt), ("CLI/vps_ops", cli_txt), ("Swift", vps_txt)):
        if not all(f'"domain:{_md}"' in _vps_src_txt for _md in ("fb.watch", "fb.gg", "instagr.am", "ig.me", "m.me", "meta.com")):
            print(f"[FAIL] Regression gate B23: {_vps_src_nm} missing Meta short-link Control D DNS domains", file=sys.stderr)
            ok = False
    if "chainProxyDialers" not in mb_txt or "chainEntryTarget" not in mb_txt or "chainEntryLeafName" not in mb_txt:
        print("[FAIL] Regression gate B23: Swift chainProxyDialers / chainEntryTarget / chainEntryLeafName parity missing", file=sys.stderr)
        ok = False
    if (
        'Text("Android / TV / ПК")' in all_swift
        or 'model.tr("Android / TV / ПК", "Android / TV / Desktop")' not in all_swift
        or "≤20 узлов" in all_swift
        or "≤20 proxies" in all_swift
        or "softTopScrollEdgeEffect()" not in all_swift
        or "scrollEdgeEffectStyle" not in all_swift
        or "#available(macOS 26.0, *)" not in docs_reader_txt
    ):
        print("[FAIL] Regression gate B22: stale UI string or missing macOS 26 #available guard", file=sys.stderr)
        ok = False

    _sbx_guard = "guard !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil"
    if (
        cfg_txt.count("var enabled: Bool = true") < 3
        or '"alwaysShowQrCodes": config.alwaysShowQrCodes' not in cfg_txt
        or "rules.filter(\\.enabled)" not in mb_txt
        or not re.search(r"(?:private\s+final|final)\s+class\s+QRCursorHider", all_swift)
        or not re.search(r"(?:private\s+)?struct\s+QRHoverSectionCard", all_swift)
        or "SetupCardSection" in all_swift
        or "QRHoverCoordinator" in all_swift
        or "didResignKeyNotification" not in all_swift
        or "didBecomeKeyNotification" not in all_swift
        or "isPointerInside" not in all_swift
        or all_swift.count(_sbx_guard) < 4
        or _sbx_guard not in upd_txt
        or "willStartLiveScrollNotification" not in all_swift
        or "NSCursor.hide()" not in all_swift
        or "NSCursor.unhide()" not in all_swift
        or "CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)" not in all_swift
        or 'CABasicAnimation(keyPath: "opacity")' not in all_swift
        or "final class QRCardHoverController" not in all_swift
        or "final class QRCodeLayerNSView" not in all_swift
        or "private static let qrCache" not in all_swift
        or "final class CachedQRPair" not in all_swift
        or "gaussianBlur()" not in all_swift
        or ".blur(radius: isBlurred" in all_swift
        or "size: 164" not in all_swift
        or ".frame(minWidth: hasTwoDigitNumbers ? 22 : 15, alignment: .leading)" not in all_swift
        or "stagedRulesByProfile" not in all_swift
        or "saveRuleChanges" not in all_swift
        or "revertRuleChanges" not in all_swift
        or "games[gi].enabled = newVal" not in all_swift
        or "rules[ri].enabled = newVal" not in all_swift
        or '"always-show-qr"' not in cli_txt
        or '"auto-generate-profile-name"' not in cli_txt
        or "attempts: int = 2" not in diag_txt
        or "Использовать меньше трафика" in all_swift
        or "InvisibleCursorOverlay" in all_swift
        or "rabbitHoleHoveredRows" in all_swift
    ):
        print("[FAIL] Regression gate B24: Swift staged rules / pre-blurred QR / QRCursorHider / sandbox guard / CLI parity check failed", file=sys.stderr)
        ok = False

    return ok


def run_all() -> bool:
    srcs = read_swift_sources()
    mod = load_subgen_module("shytokryto_subgen_static")
    ok = run_batch2_invariants(srcs)
    if not run_gate_a_static_invariants(srcs):
        ok = False
    if not run_batch_static_gates(srcs, mod):
        ok = False
    return ok


if __name__ == "__main__":
    raise SystemExit(0 if run_all() else 1)
