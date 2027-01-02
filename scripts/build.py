#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Build & verify shytokryto v0.1.5 artifacts from modular sources.

Never prints secret values to stdout/stderr.
Works on clean Macs with Xcode Command Line Tools alone (falls back to sips + iconutil if actool is absent).
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
SWIFT_DIR = ROOT / "macos/Sources"
APP_ICON_DIR = ROOT / "macos/Assets/AppIcon"
SHIELD_WEB_PNG = ROOT / "macos/Assets/shield-web.png"
SINGBOX_LOGO_PNG = ROOT / "macos/Assets/singbox-logo.png"
CLASHMI_LOGO_PNG = ROOT / "macos/Assets/clashmi-logo.png"
RABBITHOLE_LOGO_PNG = ROOT / "macos/Assets/rabbithole-logo.png"
AI_PROMPT_RU_MD = ROOT / "macos/Assets/ai-prompt-ru.md"
AI_PROMPT_EN_MD = ROOT / "macos/Assets/ai-prompt-en.md"
FLAGS_DIR = ROOT / "macos/Assets/Flags"
DAEMONS_DIR = ROOT / "macos/daemons"
DOCS_DIR = ROOT / "docs"
APPLY_SRC = ROOT / "cli/apply.py"
CLI_SRC = ROOT / "cli/shytokryto.py"
MCP_SRC = ROOT / "cli/shytokryto_mcp.py"
CLI_COMMON_SRC = ROOT / "cli/_common.py"
DIAG_SRC = ROOT / "cli/diag.py"
RULES_SYNC_SRC = ROOT / "cli/rules_sync.py"
SUBGEN_SRC = ROOT / "vps/shytokryto-subgen.py"
VPS_OPS_SRC = ROOT / "vps/vps_ops.py"
SYSCTL_SRC = ROOT / "vps/99-shytokryto.conf"
SETUP_VPS_SRC = ROOT / "vps/setup-vps.sh"
DIST_DIR = ROOT / "dist"
VERSION_STR = (ROOT / "VERSION").read_text(encoding="utf-8").strip() if (ROOT / "VERSION").exists() else "0.1.5"
_SYS_APP_BUNDLE = pathlib.Path("/Applications/shytokryto.app")
_USR_APP_BUNDLE = pathlib.Path.home() / "Applications/shytokryto.app"
APP_BUNDLE = _SYS_APP_BUNDLE if os.access("/Applications", os.W_OK) else _USR_APP_BUNDLE
SUPPORT_DIR = pathlib.Path.home() / "Library/Application Support/shytokryto"
APP_DOMAIN = "local.shytokryto.menubar"

TRACKED_SECRET_SCAN_DIRS = [
    ROOT / ".agents",
    ROOT / "macos",
    ROOT / "cli",
    ROOT / "docs",
    ROOT / "scripts",
    ROOT / "tests",
    ROOT / "vps",
    ROOT / "site",
    ROOT / "Casks",
    ROOT / "README.md",
    ROOT / "README.en.md",
    ROOT / "CONTRIBUTING.md",
    ROOT / "AGENTS.md",
    ROOT / "CLAUDE.md",
    ROOT / "TODO.md",
    ROOT / "mise.toml",
    ROOT / "Brewfile",
]

SECRET_KEYS_TO_GUARD = (
    "uuid", "publicKey", "privateKey", "shortId", "hy2Password", "vpnSubUrl",
    "panel3xuiPath", "panel3xuiUsername", "panel3xuiPassword",
    "clashApiSecret", "githubUpdateToken", "remoteSingBoxUrl",
)


def detect_lang():
    env_l = (os.environ.get("SHYTOKRYTO_LANG") or "").strip().lower()
    if env_l in ("ru", "en"):
        return env_l
    try:
        r = subprocess.run(["defaults", "read", APP_DOMAIN, "shytokryto.lang"], text=True, capture_output=True, timeout=2)
        if r.returncode == 0:
            v = r.stdout.strip().lower()
            if v in ("ru", "en"):
                return v
    except Exception:
        pass
    return "ru"


LANG = detect_lang()


def tr(ru, en):
    return en if LANG == "en" else ru


def swift_source_files():
    return [str(p) for p in sorted(SWIFT_DIR.glob("*.swift"))]


def compile_swift(out_bin, arch=None):
    files = swift_source_files()
    arch = arch or platform.machine() or "arm64"
    threads = str(max(2, os.cpu_count() or 4))
    cmd = [
        "swiftc", "-O", "-whole-module-optimization", "-num-threads", threads,
        "-warnings-as-errors", "-target", f"{arch}-apple-macos15.0", *files,
        "-framework", "Cocoa",
        "-framework", "SwiftUI",
        "-framework", "LocalAuthentication",
        "-framework", "Network",
        "-framework", "ServiceManagement",
        "-framework", "CoreImage",
        "-framework", "CryptoKit",
        "-framework", "UserNotifications",
        "-o", str(out_bin),
    ]
    return subprocess.run(cmd, capture_output=True, text=True)


def compile_swift_universal(out_bin):
    """Compiles a Universal macOS binary (arm64 + x86_64) via lipo when available."""
    lipo_bin = shutil.which("lipo")
    if not lipo_bin:
        return compile_swift(out_bin)
    arm_bin = out_bin.with_name(out_bin.name + ".arm64")
    x64_bin = out_bin.with_name(out_bin.name + ".x86_64")
    try:
        r_arm = compile_swift(arm_bin, arch="arm64")
        if r_arm.returncode != 0 or r_arm.stdout.strip() or r_arm.stderr.strip():
            return r_arm
        r_x64 = compile_swift(x64_bin, arch="x86_64")
        if r_x64.returncode != 0 or r_x64.stdout.strip() or r_x64.stderr.strip():
            return r_x64
        lipo_cmd = [lipo_bin, "-create", str(arm_bin), str(x64_bin), "-output", str(out_bin)]
        r_lipo = subprocess.run(lipo_cmd, capture_output=True, text=True)
        if r_lipo.returncode != 0 or r_lipo.stdout.strip() or r_lipo.stderr.strip():
            return r_lipo
        r_info = subprocess.run([lipo_bin, "-info", str(out_bin)], capture_output=True, text=True)
        if r_info.returncode != 0 or "arm64" not in r_info.stdout or "x86_64" not in r_info.stdout:
            return subprocess.CompletedProcess(
                [lipo_bin, "-info", str(out_bin)],
                1,
                r_info.stdout,
                r_info.stderr or "lipo -info missing arm64/x86_64 slices",
            )
        return subprocess.CompletedProcess(lipo_cmd, 0, "", "")
    finally:
        arm_bin.unlink(missing_ok=True)
        x64_bin.unlink(missing_ok=True)


def check_no_secret_leaks():
    _skip_suffixes = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".ico", ".icns", ".car", ".zip", ".dmg", ".srs", ".mrs"}
    files = []
    seen_paths = set()
    _skip_names = {".DS_Store"}
    try:
        git_r = subprocess.run(["git", "-C", str(ROOT), "ls-files", "--cached", "--others", "--exclude-standard", "-z"], capture_output=True, timeout=5)
        if git_r.returncode == 0 and git_r.stdout:
            for rel_b in git_r.stdout.split(b"\x00"):
                if not rel_b:
                    continue
                fp = ROOT / rel_b.decode("utf-8", errors="ignore")
                if fp.is_file() and fp.name not in _skip_names and "__pycache__" not in fp.parts and fp.suffix.lower() not in _skip_suffixes and fp not in seen_paths:
                    seen_paths.add(fp)
                    files.append(fp)
    except Exception:
        pass
    if not files:
        for p in TRACKED_SECRET_SCAN_DIRS:
            if p.is_file() and p not in seen_paths:
                seen_paths.add(p)
                files.append(p)
            elif p.is_dir():
                for fp in p.rglob("*"):
                    if fp.is_file() and fp.name not in _skip_names and "__pycache__" not in fp.parts and fp.suffix.lower() not in _skip_suffixes and fp not in seen_paths:
                        seen_paths.add(fp)
                        files.append(fp)

    guarded = []
    rt_path = SUPPORT_DIR / "secrets_runtime.json"
    if rt_path.exists():
        try:
            sec = json.loads(rt_path.read_text(encoding="utf-8"))
            for k in SECRET_KEYS_TO_GUARD:
                v = str(sec.get(k) or "").strip()
                if len(v) >= 6:
                    guarded.append((k, v))
            sub_map = sec.get("subUrlsById") or {}
            if isinstance(sub_map, dict):
                for sid, surl in sub_map.items():
                    sv = str(surl or "").strip()
                    if len(sv) >= 8:
                        guarded.append((f"sub:{sid[:8]}", sv))
            rtok_map = sec.get("remoteSubTokensByProfileId") or {}
            if isinstance(rtok_map, dict):
                for pid, tok in rtok_map.items():
                    tv = str(tok or "").strip()
                    if len(tv) >= 8:
                        guarded.append((f"rtok:{pid[:8]}", tv))
        except Exception:
            pass
    cfg_path = SUPPORT_DIR / "config_state.json"
    if cfg_path.exists():
        try:
            cfg_obj = json.loads(cfg_path.read_text(encoding="utf-8"))
            for k in ("serverIp", "serverName", "savedCustomSniDomain", "sshTarget"):
                v = str(cfg_obj.get(k) or "").strip()
                if (
                    len(v) >= 5
                    and not v.startswith(("203.0.113.", "198.51.100.", "192.0.2.", "127."))
                    and "example.com" not in v
                    and v not in ("vps-de", "vps-main")
                ):
                    guarded.append((k, v))
            for idx, prof_obj in enumerate(cfg_obj.get("profiles") or []):
                if isinstance(prof_obj, dict):
                    rtok = str(prof_obj.get("remoteSubToken") or "").strip()
                    if len(rtok) >= 12:
                        guarded.append((f"profile[{idx}].remoteSubToken", rtok))
        except Exception:
            pass

    leaks = []
    home_path_rx = re.compile(r"/Users/[A-Za-z0-9._-]+")
    home_linux_rx = re.compile(r"/home/[A-Za-z0-9._-]+")
    pem_rx = re.compile(r"-----BEGIN " + r"(?:OPENSSH|RSA|EC|DSA|PGP) PRIVATE KEY-----")
    gh_tok_rx = re.compile(r"\b(?:ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b")
    uri_cred_rx = re.compile(r"(?:vless|vmess|trojan|ss|hysteria2|hy2|tuic|anytls|wg|wireguard|socks5|shadowtls|shadow-tls|mieru)://[^\s\"'<>]{16,}@(?!(?:198\.51\.100\.|203\.0\.113\.|192\.0\.2\.|127\.0\.0\.|example\.com))[A-Za-z0-9.-]+")
    import getpass as _gp
    active_user = (_gp.getuser() or "").strip()
    generic_users = {"root", "admin", "user", "runner", "github", "vscode", "ubuntu", "nobody"}
    check_active_user = len(active_user) >= 5 and active_user.lower() not in generic_users
    active_user_bytes = active_user.encode("utf-8") if check_active_user else b""
    for fp in files:
        try:
            txt = fp.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        for k, val in guarded:
            if val in txt:
                leaks.append((str(fp.relative_to(ROOT)), k))
        if home_path_rx.search(txt) or home_linux_rx.search(txt):
            leaks.append((str(fp.relative_to(ROOT)), "personalHomePath"))
        if check_active_user and active_user in txt:
            leaks.append((str(fp.relative_to(ROOT)), "activeUserHandle"))
        if pem_rx.search(txt):
            leaks.append((str(fp.relative_to(ROOT)), "privateKeyBlock"))
        if gh_tok_rx.search(txt):
            leaks.append((str(fp.relative_to(ROOT)), "githubToken"))
        if uri_cred_rx.search(txt):
            leaks.append((str(fp.relative_to(ROOT)), "liveProxyUri"))

    # Also scan binary assets (PNG/ICNS/PDF/media metadata & strings) for personal paths or usernames
    for asset_dir in (ROOT / "macos" / "Assets", ROOT / "docs" / "images", ROOT / "site" / "assets"):
        if not asset_dir.exists():
            continue
        for ap in sorted(asset_dir.rglob("*")):
            if not ap.is_file():
                continue
            try:
                blob = ap.read_bytes()
            except Exception:
                continue
            if (
                b"/Users/" in blob
                or b"/home/" in blob
                or (active_user_bytes and active_user_bytes in blob)
            ):
                leaks.append((str(ap.relative_to(ROOT)), "assetMetadataPersonalPath"))

    if leaks:
        for rel, k in leaks:
            print(tr(
                f"[LEAK] Обнаружен секрет или личный путь '{k}' в файле репозитория: {rel}",
                f"[LEAK] Secret or personal path '{k}' detected in repository file: {rel}",
            ), file=sys.stderr)
        return False
    print(tr(
        f"[OK] Проверка секретов и личных путей: 0 утечек в {len(files)} файлах репозитория",
        f"[OK] Secret & personal-path scan: 0 leaks across {len(files)} repository files",
    ))
    return True


def check_sources():
    tests_dir = str(ROOT / "tests")
    if tests_dir not in sys.path:
        sys.path.insert(0, tests_dir)
    import test_cli_and_docs_gates
    import test_daemons_and_cli
    import test_failover_stress
    import test_onboarding_flow
    import test_routing_gates
    import test_routing_matrix
    import test_static_gates
    import test_subgen_parsers

    ok = True
    if not test_cli_and_docs_gates.run_all():
        ok = False
    if not test_static_gates.run_all():
        ok = False
    if not test_routing_gates.run_all():
        ok = False
    if not test_subgen_parsers.run_all():
        ok = False
    if not test_routing_matrix.run_all():
        ok = False
    if not test_daemons_and_cli.run_all():
        ok = False
    if not test_failover_stress.run_all():
        ok = False
    if not test_onboarding_flow.run_all():
        ok = False

    # 4. Swift check (compile all macos/Sources/*.swift with 0 errors, 0 warnings + run --self-test-ui)
    if shutil.which("swiftc"):
        with tempfile.TemporaryDirectory(prefix="shytokryto_check_") as _chk_dir:
            tmp_stage = pathlib.Path(_chk_dir) / "shytokryto_check_app.app"
            tmp_bin = pathlib.Path(_chk_dir) / "shytokryto_check_bin"
            r = compile_swift(tmp_bin)
            if r.returncode != 0 or r.stdout.strip() or r.stderr.strip():
                tmp_bin.unlink(missing_ok=True)
                print(f"[FAIL] swiftc -O:\n{r.stdout}{r.stderr}", file=sys.stderr)
                ok = False
            else:
                print(f"[OK] swiftc -O clean ({len(list(SWIFT_DIR.glob('*.swift')))} Swift files, 0 errors, 0 warnings)")
                stage_app_bundle(
                    tmp_bin,
                    tmp_stage,
                    include_daemons=False,
                    include_setup=False,
                    include_info_plist=False,
                    codesign_mode="none",
                )
                res_d = tmp_stage / "Contents/Resources"
                missing_icns = [v for v in ICON_VARIANTS if not (res_d / f"{v}.icns").exists() or (res_d / f"{v}.icns").stat().st_size == 0]
                stray_assets = [a for a in ("readme-icon.png", "readme-screenshot.png") if (res_d / a).exists()]
                if stray_assets:
                    print(f"[FAIL] Bundle Resources leaked non-runtime README assets: {stray_assets}", file=sys.stderr)
                    ok = False
                elif missing_icns:
                    print(f"[FAIL] App icon bundle missing non-empty .icns: {missing_icns}", file=sys.stderr)
                    ok = False
                elif shutil.which("xcrun") and subprocess.run(["xcrun", "--find", "actool"], capture_output=True).returncode == 0:
                    acar = res_d / "Assets.car"
                    if not acar.exists() or acar.stat().st_size == 0:
                        print("[FAIL] actool available but Assets.car missing/empty", file=sys.stderr)
                        ok = False
                test_bin = tmp_stage / "Contents/MacOS/shytokryto"
                with tempfile.TemporaryDirectory(prefix="shytokryto_ui_test_") as sb_dir:
                    yaml_out = pathlib.Path(sb_dir) / "yaml_out"
                    yaml_out.mkdir()
                    sb_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=sb_dir, SHYTOKRYTO_SELF_TEST_OUT=str(yaml_out))
                    ui_r = subprocess.run([str(test_bin), "--self-test-ui"], env=sb_env, capture_output=True, text=True, timeout=60)
                    mihomo_bin = shutil.which("mihomo") or next((p for p in ("/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo") if os.path.exists(p)), None)
                    yamls = sorted(yaml_out.glob("*.yaml"))
                    if ui_r.returncode == 0 and mihomo_bin and yamls:
                        with concurrent.futures.ThreadPoolExecutor(max_workers=min(4, len(yamls))) as mh_pool:
                            bad = []
                            for y, mt in zip(yamls, mh_pool.map(lambda yf: subprocess.run([mihomo_bin, "-t", "-d", sb_dir, "-f", str(yf)], capture_output=True, text=True, timeout=60), yamls)):
                                if mt.returncode != 0:
                                    bad.append(f"{y.name}: {(mt.stdout + mt.stderr).strip().splitlines()[-2:]}")
                        if bad:
                            print("[FAIL] Swift-generated mihomo YAML invalid:\n  " + "\n  ".join(bad), file=sys.stderr)
                            ok = False
                        else:
                            print(f"[OK] mihomo -t clean ({len(yamls)} Swift-generated YAML configs)")
                    elif ui_r.returncode == 0 and mihomo_bin and not yamls:
                        print("[FAIL] --self-test-ui produced 0 Swift-generated YAML configs for mihomo -t", file=sys.stderr)
                        ok = False
                    elif ui_r.returncode == 0 and not mihomo_bin:
                        print("[WARN] mihomo not found — skipped Swift YAML validation")

                    if not test_cli_and_docs_gates.run_b7_b8_swift_cli_gates(test_bin):
                        ok = False
                if ui_r.returncode != 0:
                    print(f"[FAIL] --self-test-ui failed:\n{ui_r.stdout}{ui_r.stderr}", file=sys.stderr)
                    ok = False
                else:
                    msg = ui_r.stdout.strip().splitlines()[-1] if ui_r.stdout.strip() else "UI layout checks passed"
                    print(f"[OK] --self-test-ui clean ({msg})")
    return ok

ICON_VARIANTS = ("off", "success", "warning", "error")


def fallback_iconutil_icns(res_dir: pathlib.Path):
    """Build .icns files for all 4 status variants via Swift AppKit squircle + iconutil when actool is absent."""
    if not shutil.which("sips") or not shutil.which("iconutil"):
        return
    with tempfile.TemporaryDirectory(prefix="shytokryto_iconset_") as _icon_tmp:
        tmp_icon = pathlib.Path(_icon_tmp)
        sizes = [
            (16, "icon_16x16.png"),
            (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"),
            (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"),
            (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"),
            (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"),
            (1024, "icon_512x512@2x.png"),
        ]
        for variant in ICON_VARIANTS:
            src_png = APP_ICON_DIR / f"{variant}.icon/Assets/{variant}-2k.png"
            if not src_png.exists():
                continue
            squircle_png = tmp_icon / f"{variant}_1024.png"
            subprocess.run(
                [
                    "swift", "-e",
                    f"""
import AppKit
let src = NSImage(contentsOfFile: "{src_png}")!
let sz = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: sz, pixelsHigh: sz, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let inset: CGFloat = 100
let r = NSRect(x: inset, y: inset, width: CGFloat(sz) - inset * 2, height: CGFloat(sz) - inset * 2)
let path = NSBezierPath(roundedRect: r, xRadius: 185, yRadius: 185)
path.addClip()
NSColor.white.setFill()
r.fill()
src.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1.0)
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "{squircle_png}"))
""",
                ],
                capture_output=True,
                check=False,
            )
            base_png = squircle_png if squircle_png.exists() else src_png
            iconset = tmp_icon / f"{variant}.iconset"
            iconset.mkdir(parents=True, exist_ok=True)
            for px, fname in sizes:
                subprocess.run(
                    ["sips", "-z", str(px), str(px), str(base_png), "--out", str(iconset / fname)],
                    capture_output=True,
                    check=False,
                )
            out_icns = res_dir / f"{variant}.icns"
            subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out_icns)], capture_output=True, check=False)


def compile_app_icons(res_dir: pathlib.Path):
    bundles = {v: APP_ICON_DIR / f"{v}.icon" for v in ICON_VARIANTS if (APP_ICON_DIR / f"{v}.icon").exists()}
    if not bundles:
        return
    has_actool = (
        shutil.which("xcrun") is not None
        and subprocess.run(["xcrun", "--find", "actool"], capture_output=True).returncode == 0
    )
    if not has_actool:
        fallback_iconutil_icns(res_dir)
        return

    with tempfile.TemporaryDirectory(prefix="shytokryto_icons_") as _icons_tmp:
        tmp_dir = pathlib.Path(_icons_tmp)
        base_flags = [
            "--output-format", "human-readable-text",
            "--warnings", "--errors",
            "--enable-on-demand-resources", "NO",
            "--development-region", "en",
            "--target-device", "mac",
            "--minimum-deployment-target", "15.0",
            "--platform", "macosx",
        ]
        primary = "off" if "off" in bundles else next(iter(bundles))
        r_all = subprocess.run(
            [
                "xcrun", "actool",
                *[str(bundles[k]) for k in ICON_VARIANTS if k in bundles],
                "--compile", str(res_dir),
                "--output-partial-info-plist", str(tmp_dir / "partial.plist"),
                "--app-icon", primary,
                "--include-all-app-icons",
                *base_flags,
            ],
            capture_output=True, text=True,
        )
        if r_all.returncode != 0:
            (res_dir / "Assets.car").unlink(missing_ok=True)
            fallback_iconutil_icns(res_dir)
            return
        assets_car = res_dir / "Assets.car"
        if assets_car.exists() and assets_car.stat().st_size == 0:
            assets_car.unlink(missing_ok=True)
            fallback_iconutil_icns(res_dir)
            return

        for variant in ICON_VARIANTS:
            if variant not in bundles:
                continue
            if variant == primary and (res_dir / f"{variant}.icns").exists():
                continue
            v_out = tmp_dir / f"out_{variant}"
            v_out.mkdir(parents=True, exist_ok=True)
            rv = subprocess.run(
                [
                    "xcrun", "actool",
                    str(bundles[variant]),
                    "--compile", str(v_out),
                    "--output-partial-info-plist", str(tmp_dir / f"partial_{variant}.plist"),
                    "--app-icon", variant,
                    *base_flags,
                ],
                capture_output=True, text=True,
            )
            icns = v_out / f"{variant}.icns"
            if rv.returncode == 0 and icns.exists() and icns.stat().st_size > 0:
                shutil.copy2(icns, res_dir / f"{variant}.icns")

        # Guarantee all 4 .icns files exist alongside Assets.car (fallback via iconutil if actool omitted one)
        if any(not (res_dir / f"{v}.icns").exists() or (res_dir / f"{v}.icns").stat().st_size == 0 for v in ICON_VARIANTS):
            tmp_fallback = tmp_dir / "fallback_icns"
            tmp_fallback.mkdir(parents=True, exist_ok=True)
            fallback_iconutil_icns(tmp_fallback)
            for v in ICON_VARIANTS:
                target_icns = res_dir / f"{v}.icns"
                fb_icns = tmp_fallback / f"{v}.icns"
                if (not target_icns.exists() or target_icns.stat().st_size == 0) and fb_icns.exists():
                    shutil.copy2(fb_icns, target_icns)


def sync_support_scripts():
    SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(SUPPORT_DIR, 0o700)
    except OSError:
        pass
    for src, dst_name in (
        (APPLY_SRC, "apply.py"),
        (CLI_SRC, "cli.py"),
        (MCP_SRC, "shytokryto_mcp.py"),
        (DIAG_SRC, "diag.py"),
        (RULES_SYNC_SRC, "rules_sync.py"),
        (SUBGEN_SRC, "subgen.py"),
    ):
        if src.exists():
            dst = SUPPORT_DIR / dst_name
            shutil.copy2(src, dst)
            dst.chmod(0o755)
    for src, dst_name in (
        (SYSCTL_SRC, "99-shytokryto.conf"),
        (CLI_COMMON_SRC, "_common.py"),
        (VPS_OPS_SRC, "vps_ops.py"),
        (ROOT / "VERSION", "VERSION"),
    ):
        if src.exists():
            dst = SUPPORT_DIR / dst_name
            shutil.copy2(src, dst)
            dst.chmod(0o644)


def _app_running():
    return subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode == 0


def _wait_app_exit(timeout):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not _app_running():
            return True
        time.sleep(0.25)
    return not _app_running()


def quit_running_app():
    """Quit shytokryto.app and WAIT until the process is gone.

    A stale in-memory app surviving a reinstall would later re-save
    config_state.json in its old format (e.g. v1 with plaintext secrets),
    so the binary is never replaced or relaunched while it still runs.
    """
    if not _app_running():
        return
    subprocess.run(["osascript", "-e",
                    'if application id "local.shytokryto.menubar" is running then '
                    'tell application id "local.shytokryto.menubar" to quit'],
                   capture_output=True)
    if _wait_app_exit(8):
        return
    subprocess.run(["pkill", "-x", "shytokryto"], capture_output=True)
    if _wait_app_exit(2):
        return
    subprocess.run(["pkill", "-9", "-x", "shytokryto"], capture_output=True)
    _wait_app_exit(2)


def _render_info_plist() -> str:
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>shytokryto</string>
  <key>CFBundleIconFile</key><string>off</string>
  <key>CFBundleIconName</key><string>off</string>
  <key>CFBundleIdentifier</key><string>local.shytokryto.menubar</string>
  <key>CFBundleName</key><string>shytokryto</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>{VERSION_STR}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><false/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>shytokryto detects your local LAN address for developer URLs and verifies local VPN core and router connectivity.</string>
</dict>
</plist>
"""


def _write_infoplist_lproj(res_dir: pathlib.Path) -> None:
    en_lproj = res_dir / "en.lproj"
    ru_lproj = res_dir / "ru.lproj"
    en_lproj.mkdir(parents=True, exist_ok=True)
    ru_lproj.mkdir(parents=True, exist_ok=True)
    (en_lproj / "InfoPlist.strings").write_text(
        '"NSLocalNetworkUsageDescription" = "shytokryto detects your local LAN address for developer URLs and verifies local VPN core and router connectivity.";\n',
        encoding="utf-8",
    )
    (ru_lproj / "InfoPlist.strings").write_text(
        '"NSLocalNetworkUsageDescription" = "shytokryto определяет локальный адрес LAN для ссылок разработчика и проверяет локальные службы туннеля и роутера.";\n',
        encoding="utf-8",
    )


def _resolve_codesign_identity(prefer_local_identity: bool = False):
    explicit = os.environ.get("SHYTOKRYTO_CODESIGN_ID", "").strip()
    if explicit:
        return explicit, ("Developer ID" in explicit)
    if prefer_local_identity and shutil.which("security"):
        try:
            res = subprocess.run(
                ["security", "find-identity", "-v", "-p", "codesigning"],
                capture_output=True,
                text=True,
                timeout=5,
            )
            if res.returncode == 0 and res.stdout:
                candidates = re.findall(r'\b([0-9A-F]{40})\s+"([^"]+)"', res.stdout)
                for prefix in ("shytokryto", "Developer ID Application:", "Apple Development:"):
                    for sha1, label in candidates:
                        matched = (prefix in label.lower()) if prefix == "shytokryto" else label.startswith(prefix)
                        if matched:
                            return sha1, label.startswith("Developer ID")
        except Exception:
            pass
    return "-", False


def _codesign_app(app_path: pathlib.Path, check: bool = False, prefer_local_identity: bool = False) -> None:
    identity, is_dev_id = _resolve_codesign_identity(prefer_local_identity=prefer_local_identity)
    cmd = ["codesign", "--force", "--deep", "--sign", identity]
    if is_dev_id:
        cmd.extend(["--options", "runtime", "--timestamp"])
    cmd.append(str(app_path))
    res = subprocess.run(cmd, capture_output=True, text=True)
    if res.returncode != 0 and identity != "-":
        subprocess.run(["codesign", "--force", "--deep", "--sign", "-", str(app_path)], capture_output=True, check=check)
        return
    if check and res.returncode != 0:
        raise subprocess.CalledProcessError(res.returncode, cmd, output=res.stdout, stderr=res.stderr)


def stage_app_bundle(
    tmp_bin: pathlib.Path,
    stage_app: pathlib.Path,
    *,
    include_daemons: bool = True,
    include_setup: bool = True,
    include_info_plist: bool = True,
    codesign_mode: str = "release",
) -> pathlib.Path:
    """Shared .app staging helper used by --check, --app, --dmg, and --screenshots."""
    (stage_app / "Contents/MacOS").mkdir(parents=True, exist_ok=True)
    res_dir = stage_app / "Contents/Resources"
    res_dir.mkdir(parents=True, exist_ok=True)
    compile_app_icons(res_dir)
    if DOCS_DIR.exists():
        shutil.copytree(DOCS_DIR, res_dir / "docs")
    if FLAGS_DIR.exists():
        shutil.copytree(FLAGS_DIR, res_dir / "flags")
    if include_daemons and DAEMONS_DIR.exists():
        shutil.copytree(DAEMONS_DIR, res_dir / "daemons")
    scripts_to_copy = [
        (SUBGEN_SRC, "subgen.py"),
        (CLI_SRC, "cli.py"),
        (MCP_SRC, "shytokryto_mcp.py"),
        (APPLY_SRC, "apply.py"),
        (DIAG_SRC, "diag.py"),
        (RULES_SYNC_SRC, "rules_sync.py"),
    ]
    if include_setup:
        scripts_to_copy.append((SETUP_VPS_SRC, "setup-vps.sh"))
    for src_script, dst_name in scripts_to_copy:
        if src_script.exists():
            dst_s = res_dir / dst_name
            shutil.copy2(src_script, dst_s)
            dst_s.chmod(0o755)
    for mod_src, mod_dst in ((CLI_COMMON_SRC, "_common.py"), (VPS_OPS_SRC, "vps_ops.py")):
        if mod_src.exists():
            dst_m = res_dir / mod_dst
            shutil.copy2(mod_src, dst_m)
            dst_m.chmod(0o644)
    if include_setup:
        if SYSCTL_SRC.exists():
            shutil.copy2(SYSCTL_SRC, res_dir / "99-shytokryto.conf")
        if (ROOT / "VERSION").exists():
            shutil.copy2(ROOT / "VERSION", res_dir / "VERSION")
            (res_dir / "VERSION").chmod(0o644)
        if (ROOT / "LICENSE").exists():
            shutil.copy2(ROOT / "LICENSE", res_dir / "LICENSE")
            (res_dir / "LICENSE").chmod(0o644)
    for asset in (
        SHIELD_WEB_PNG,
        SINGBOX_LOGO_PNG,
        CLASHMI_LOGO_PNG,
        RABBITHOLE_LOGO_PNG,
        AI_PROMPT_RU_MD,
        AI_PROMPT_EN_MD,
    ):
        if asset.exists():
            shutil.copy2(asset, res_dir / asset.name)

    target_bin = stage_app / "Contents/MacOS/shytokryto"
    shutil.move(str(tmp_bin), str(target_bin))
    target_bin.chmod(0o755)

    if include_info_plist:
        (stage_app / "Contents/Info.plist").write_text(_render_info_plist(), encoding="utf-8")
        _write_infoplist_lproj(res_dir)
    if codesign_mode in ("local", "release"):
        _codesign_app(stage_app, check=True, prefer_local_identity=(codesign_mode == "local"))
    return res_dir


def build_app(relaunch=False):
    if not shutil.which("swiftc"):
        print(tr(
            "[ОШИБКА] swiftc не найден. Установи Xcode Command Line Tools: xcode-select --install",
            "[ERROR] swiftc not found. Install Xcode Command Line Tools: xcode-select --install",
        ), file=sys.stderr)
        sys.exit(1)

    with tempfile.TemporaryDirectory(prefix="shytokryto_build_") as tmp_dir_str:
        tmp_dir = pathlib.Path(tmp_dir_str)
        tmp_bin = tmp_dir / "shytokryto_build_bin"
        r = compile_swift(tmp_bin)
        if r.returncode != 0 or r.stdout.strip() or r.stderr.strip():
            print(f"[ERROR] swiftc -O:\n{r.stdout}{r.stderr}", file=sys.stderr)
            sys.exit(1)

        quit_running_app()

        stage_app = tmp_dir / "shytokryto.app"
        stage_app_bundle(tmp_bin, stage_app, codesign_mode="local")

        APP_BUNDLE.parent.mkdir(parents=True, exist_ok=True)
        bak_bundle = APP_BUNDLE.parent / ".shytokryto.build.old.app"
        shutil.rmtree(bak_bundle, ignore_errors=True)
        had_existing = APP_BUNDLE.exists()
        if had_existing:
            APP_BUNDLE.rename(bak_bundle)
        try:
            shutil.move(str(stage_app), str(APP_BUNDLE))
        except Exception:
            if had_existing and bak_bundle.exists() and not APP_BUNDLE.exists():
                bak_bundle.rename(APP_BUNDLE)
            raise
        finally:
            if APP_BUNDLE.exists():
                shutil.rmtree(bak_bundle, ignore_errors=True)
        if APP_BUNDLE == _SYS_APP_BUNDLE and _USR_APP_BUNDLE.exists():
            shutil.rmtree(_USR_APP_BUNDLE, ignore_errors=True)
    lsreg = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if os.path.exists(lsreg):
        subprocess.run([lsreg, "-f", str(APP_BUNDLE)], capture_output=True, check=False)
    subprocess.run(["touch", str(APP_BUNDLE)], capture_output=True, check=False)
    subprocess.run(["killall", "iconservicesagent"], capture_output=True, check=False)
    sync_support_scripts()
    print(tr(f"[OK] Собран и подписан: {APP_BUNDLE} (v{VERSION_STR} + docs)", f"[OK] Built and signed: {APP_BUNDLE} (v{VERSION_STR} + docs)"))
    if relaunch:
        quit_running_app()
        subprocess.run(["open", str(APP_BUNDLE)], check=False)
        print(tr("[OK] shytokryto.app перезапущен", "[OK] shytokryto.app relaunched"))


def build_dmg():
    """Builds a clean, zero-secret distributable .dmg in dist/shytokryto.dmg."""
    # Always compile DMG without personal runtime secrets so release DMGs stay sterile!
    with tempfile.TemporaryDirectory(prefix="shytokryto_dmg_") as dmg_tmp_str:
        dmg_tmp = pathlib.Path(dmg_tmp_str)
        clean_stage = dmg_tmp / "stage"
        clean_stage.mkdir(parents=True, exist_ok=True)
        dmg_app = clean_stage / "shytokryto.app"
        tmp_bin = dmg_tmp / "shytokryto_dmg_bin"
        r = compile_swift_universal(tmp_bin)
        if r.returncode != 0 or r.stdout.strip() or r.stderr.strip():
            print(f"[ERROR] swiftc -O (DMG):\n{r.stdout}{r.stderr}", file=sys.stderr)
            sys.exit(1)

        stage_app_bundle(tmp_bin, dmg_app, codesign_mode="release")
        os.symlink("/Applications", clean_stage / "Applications")

        DIST_DIR.mkdir(parents=True, exist_ok=True)
        for stale_dmg in DIST_DIR.glob("shytokryto-*.dmg"):
            stale_dmg.unlink(missing_ok=True)
        out_dmg = DIST_DIR / "shytokryto.dmg"
        out_dmg.unlink(missing_ok=True)
        r_dmg = subprocess.run(
            [
                "hdiutil", "create",
                "-volname", "shytokryto",
                "-srcfolder", str(clean_stage),
                "-ov",
                "-format", "UDZO",
                str(out_dmg),
            ],
            capture_output=True,
            text=True,
        )
        if r_dmg.returncode != 0 or not out_dmg.exists():
            print(f"[ERROR] hdiutil create failed:\n{r_dmg.stderr}", file=sys.stderr)
            sys.exit(1)
        sha_hex = hashlib.sha256(out_dmg.read_bytes()).hexdigest()
        sums_file = DIST_DIR / "SHA256SUMS"
        sums_file.write_text(f"{sha_hex}  {out_dmg.name}\n", encoding="utf-8")
        size_mb = out_dmg.stat().st_size / (1024 * 1024)
        print(f"[OK] Built clean release DMG (0 personal secrets): {out_dmg} ({size_mb:.1f} MB, sha256={sha_hex[:12]}…)")


def render_mock_screenshots():
    if not shutil.which("swiftc"):
        print("[ERROR] swiftc not found", file=sys.stderr)
        sys.exit(1)
    with tempfile.TemporaryDirectory(prefix="shytokryto_ss_stage_") as _ss_tmp:
        _ss_root = pathlib.Path(_ss_tmp)
        ss_stage = _ss_root / "shytokryto_ss_app.app"
        tmp_bin = _ss_root / "shytokryto_ss_bin"
        r = compile_swift(tmp_bin)
        if r.returncode != 0:
            tmp_bin.unlink(missing_ok=True)
            print(f"[ERROR] swiftc:\n{r.stdout}{r.stderr}", file=sys.stderr)
            sys.exit(1)
        stage_app_bundle(
            tmp_bin,
            ss_stage,
            include_daemons=False,
            include_setup=False,
            include_info_plist=False,
            codesign_mode="none",
        )
        bin_path = ss_stage / "Contents/MacOS/shytokryto"
        out_dir = ROOT / "macos/Assets"
        out_dir.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="shytokryto_ss_") as sb_dir:
            sb_env = dict(os.environ, SHYTOKRYTO_SANDBOX_DIR=sb_dir)
            sr = subprocess.run([str(bin_path), "--mock-screenshots", str(out_dir)], env=sb_env, capture_output=True, text=True, timeout=60)
        if sr.returncode != 0:
            print(f"[ERROR] --mock-screenshots failed:\n{sr.stdout}{sr.stderr}", file=sys.stderr)
            sys.exit(1)
        print(f"[OK] Generated sterile mock screenshots in {out_dir}")


def main():
    p = argparse.ArgumentParser(description=tr("Сборщик и верификатор репозитория shytokryto", "Builder and verifier for shytokryto repository"))
    p.add_argument("--app", action="store_true", help=tr("Скомпилировать и установить /Applications/shytokryto.app", "Compile and install /Applications/shytokryto.app"))
    p.add_argument("--dmg", action="store_true", help=tr("Собрать чистый установочный образ dist/shytokryto.dmg", "Build clean distributable dist/shytokryto.dmg"))
    p.add_argument("--relaunch", action="store_true", help=tr("Перезапустить shytokryto.app после --app", "Relaunch shytokryto.app after --app"))
    p.add_argument("--check", action="store_true", help=tr("Проверить секреты, Python, shellcheck, docs и Swift (0 warnings)", "Verify secrets, Python, shellcheck, docs and Swift (0 warnings)"))
    p.add_argument("--screenshots", action="store_true", help=tr("Сгенерировать стерильные мок-скриншоты UI", "Render sterile mock UI screenshots"))
    p.add_argument("--secrets-only", action="store_true", help=tr("Проверить только отсутствие секретов в git-файлах", "Check tracked files for secret leaks only"))
    args = p.parse_args()

    if args.secrets_only:
        return 0 if check_no_secret_leaks() else 1

    if not (args.app or args.dmg or args.check or args.screenshots):
        args.app = True

    if args.check:
        ok_leaks = check_no_secret_leaks()
        ok_src = check_sources()
        if not (ok_leaks and ok_src):
            return 1

    if args.screenshots:
        render_mock_screenshots()

    if args.app:
        build_app(relaunch=args.relaunch)

    if args.dmg:
        build_dmg()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
