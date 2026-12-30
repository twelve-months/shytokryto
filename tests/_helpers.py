#!/usr/bin/env python3
"""Shared helpers and deterministic RFC 5737 fixtures for tests/ gates."""

from __future__ import annotations

import importlib.util
import json
import os
import pathlib
import shutil
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
SWIFT_DIR = ROOT / "macos" / "Sources"
ASSETS_DIR = ROOT / "macos" / "Assets"
DOCS_DIR = ROOT / "docs"
DAEMONS_DIR = ROOT / "macos" / "daemons"

APPLY_SRC = ROOT / "cli" / "apply.py"
CLI_SRC = ROOT / "cli" / "shytokryto.py"
MCP_SRC = ROOT / "cli" / "shytokryto_mcp.py"
DIAG_SRC = ROOT / "cli" / "diag.py"
RULES_SYNC_SRC = ROOT / "cli" / "rules_sync.py"
CLI_COMMON_SRC = ROOT / "cli" / "_common.py"
SUBGEN_SRC = ROOT / "vps" / "shytokryto-subgen.py"
VPS_OPS_SRC = ROOT / "vps" / "vps_ops.py"
SETUP_VPS_SRC = ROOT / "vps" / "setup-vps.sh"

CLASHMI_LOGO_PNG = ASSETS_DIR / "clashmi-logo.png"
RABBITHOLE_LOGO_PNG = ASSETS_DIR / "rabbithole-logo.png"

DUMMY_VPS_IP = "198.51.100.77"
DUMMY_UUID = "11111111-2222-3333-4444-555555555555"
DUMMY_PUB = "DummyPublicKeyZeroLeakCheck0000000000000000"
DUMMY_HY2 = "DummyHy2PassZeroLeakCheck999"


def load_subgen_module(name: str = "shytokryto_subgen"):
    """Load vps/shytokryto-subgen.py dynamically for deterministic unit testing."""
    spec = importlib.util.spec_from_file_location(name, str(SUBGEN_SRC))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def load_rules_sync_module(name: str = "shytokryto_rules_sync"):
    """Load cli/rules_sync.py dynamically for unit testing."""
    spec = importlib.util.spec_from_file_location(name, str(RULES_SYNC_SRC))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def find_singbox() -> str | None:
    return shutil.which("sing-box")


def find_mihomo() -> str | None:
    return shutil.which("mihomo") or next(
        (p for p in ("/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo") if os.path.exists(p)),
        None,
    )


def run_singbox_check(cfg_obj: dict, sb_bin: str | None = None) -> tuple[int, str]:
    """Validate an in-memory sing-box dict using `sing-box check`."""
    sb = sb_bin or find_singbox()
    if not sb:
        return 0, ""
    with tempfile.NamedTemporaryFile("w", suffix=".json", encoding="utf-8") as tf:
        json.dump(cfg_obj, tf)
        tf.flush()
        rc = subprocess.run([sb, "check", "-c", tf.name], capture_output=True, text=True, timeout=30)
        return rc.returncode, rc.stderr


def run_mihomo_check(yaml_text: str, mh_bin: str | None = None, prefix: str = "shytokryto_mh_") -> tuple[int, str]:
    """Validate a generated Mihomo YAML string using `mihomo -t` in an isolated temp dir."""
    mh = mh_bin or find_mihomo()
    if not mh:
        return 0, ""
    with tempfile.TemporaryDirectory(prefix=prefix) as mtd:
        mp = pathlib.Path(mtd) / "mh.yaml"
        mp.write_text(yaml_text, encoding="utf-8")
        rc = subprocess.run([mh, "-t", "-d", mtd, "-f", str(mp)], capture_output=True, text=True, timeout=30)
        return rc.returncode, (rc.stdout or "") + (rc.stderr or "")


def dns_rule_iter_leaf(rule):
    """Yield a DNS rule dict plus any child sub-rules under `rules`."""
    if isinstance(rule, dict):
        yield rule
        for sub in (rule.get("rules") or []):
            if isinstance(sub, dict):
                yield sub


def parse_mh_nameserver_policy(mh_text: str) -> tuple[dict[str, str], list[str]]:
    """Parse indented `nameserver-policy:` lines from generated Mihomo YAML."""
    pol_blk = mh_text.split("nameserver-policy:", 1)[1].split("\n  nameserver:", 1)[0]
    tok_map: dict[str, str] = {}
    all_toks: list[str] = []
    for ln in pol_blk.splitlines():
        if not ln.startswith("    ") or ln.startswith("      ") or ":" not in ln:
            continue
        k_raw, v_raw = ln.strip().split(":", 1)
        k_clean = k_raw.strip().strip("'\"")
        v_clean = v_raw.strip()
        for tok in (t.strip().strip("'\"") for t in k_clean.split(",")):
            if tok:
                tok_map[tok] = v_clean
                all_toks.append(tok)
    return tok_map, all_toks


def get_mh_direct_nameserver(mh_text: str) -> str:
    """Extract the `direct-nameserver:` YAML slice."""
    return mh_text.split("direct-nameserver:", 1)[1].split("\n  nameserver-policy:", 1)[0]


def read_swift_sources() -> dict[str, str]:
    """Read every Swift source under macos/Sources/ keyed by filename."""
    return {p.name: p.read_text(encoding="utf-8") for p in sorted(SWIFT_DIR.glob("*.swift"))}


def read_all_swift_text(swift_srcs: dict[str, str] | None = None) -> str:
    """Return concatenated Swift source text (tolerant of modular file splits)."""
    srcs = swift_srcs if swift_srcs is not None else read_swift_sources()
    return "\n\n".join(srcs[k] for k in sorted(srcs))


def read_combined_vps_python_sources() -> str:
    """Return combined Python CLI/VPS-ops sources for static parity assertions."""
    parts = []
    for p in (CLI_SRC, CLI_COMMON_SRC, VPS_OPS_SRC):
        if p.exists():
            parts.append(p.read_text(encoding="utf-8"))
    return "\n\n".join(parts)
