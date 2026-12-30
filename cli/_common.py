#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Shared path, sandbox, flock, atomic I/O, i18n, and SSH helpers for shytokryto CLI tools."""

from __future__ import annotations

import contextlib
import fcntl
import fnmatch
import json
import os
import pathlib
import plistlib
import pwd
import re
import shlex
import shutil
import subprocess
import sys
try:
    import tomllib  # type: ignore[import-not-found]
except Exception:  # Python < 3.11 (/usr/bin/python3 on macOS)
    tomllib = None

_SANDBOX_DIR = (os.environ.get("SHYTOKRYTO_SANDBOX_DIR") or "").strip()
try:
    _REAL_HOME = pathlib.Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
except Exception:
    _REAL_HOME = pathlib.Path.home().resolve()
_IS_SANDBOXED = bool(_SANDBOX_DIR) or (pathlib.Path.home().resolve() != _REAL_HOME)

SUPPORT_DIR = (
    (pathlib.Path(_SANDBOX_DIR) / "support")
    if _SANDBOX_DIR
    else (pathlib.Path.home() / "Library/Application Support/shytokryto")
)
CONFIG_DIR = (
    (pathlib.Path(_SANDBOX_DIR) / "config")
    if _SANDBOX_DIR
    else (pathlib.Path.home() / ".config/shytokryto")
)
INSTANCE_ID_FILE = CONFIG_DIR / "instance.id"
VAULT_KEY_PATH = CONFIG_DIR / "vault.key"

STATE_FILE = SUPPORT_DIR / "config_state.json"
STATE_JSON = STATE_FILE
RUNTIME_SECRETS_FILE = SUPPORT_DIR / "secrets_runtime.json"
RUNTIME_SECRETS_JSON = RUNTIME_SECRETS_FILE
BACKUPS_DIR = SUPPORT_DIR / "backups"
SINGBOX_OUT = SUPPORT_DIR / "sing-box.json"
MIHOMO_OUT = SUPPORT_DIR / "mihomo.yaml"
CACHE_FILE = SUPPORT_DIR / "provider_cache.json"
RULES_DIR = SUPPORT_DIR / "rules"

CTL_DIR = (
    ((pathlib.Path(_SANDBOX_DIR) / "ctl") if _SANDBOX_DIR else (pathlib.Path.home() / ".shytokryto-ctl"))
    if _IS_SANDBOXED
    else pathlib.Path("/var/db/shytokryto/ctl")
)
CORE_CTL_DIR = CTL_DIR
DESIRED_FILE = CTL_DIR / "desired.json"
CORE_DESIRED = DESIRED_FILE
WAKEUP_PIPE = CTL_DIR / "wakeup.pipe"
CORE_WAKEUP = WAKEUP_PIPE
CORE_STATUS = (
    ((pathlib.Path(_SANDBOX_DIR) / "status.json") if _SANDBOX_DIR else (pathlib.Path.home() / ".shytokryto-status.json"))
    if _IS_SANDBOXED
    else pathlib.Path("/var/db/shytokryto/status.json")
)

APP_DOMAIN = "local.shytokryto.menubar"
NOTIFY_NAME = "local.shytokryto.settingsChanged"

HTTP_204_URL = "http://captive.apple.com/hotspot-detect.html"
RU_HEALTH_URL = "https://ya.ru"
BY_HEALTH_URL = HTTP_204_URL

SECRET_CONFIG_KEYS = (
    "uuid",
    "publicKey",
    "shortId",
    "hy2Password",
    "vpnSubUrl",
    "panel3xuiPath",
    "panel3xuiUsername",
    "panel3xuiPassword",
    "clashApiSecret",
    "githubUpdateToken",
    "remoteSingBoxUrl",
    "privateKey",
)


def detect_cli_lang(argv=None, default: str = "ru", check_argv: bool = True) -> str:
    """Detect CLI UI language ('ru' or 'en') from --lang, SHYTOKRYTO_LANG, or macOS defaults."""
    if check_argv:
        args = list(sys.argv[1:] if argv is None else argv)
        found = ""
        i = 0
        while i < len(args):
            a = args[i]
            if a == "--":
                break
            if a == "--lang" and i + 1 < len(args):
                v = args[i + 1].strip().lower()
                if v in ("ru", "en"):
                    found = v
                i += 2
                continue
            if a.startswith("--lang="):
                v = a.split("=", 1)[1].strip().lower()
                if v in ("ru", "en"):
                    found = v
            i += 1
        if found:
            return found
    env_l = (os.environ.get("SHYTOKRYTO_LANG") or "").strip().lower()
    if env_l in ("ru", "en"):
        return env_l
    if default in ("ru", "en") and default != "ru":
        return default
    try:
        res = subprocess.run(
            ["defaults", "read", APP_DOMAIN, "shytokryto.lang"],
            text=True,
            capture_output=True,
            timeout=2,
        )
        if res.returncode == 0:
            v = res.stdout.strip().lower()
            if v in ("ru", "en"):
                return v
    except Exception:
        pass
    return default if default in ("ru", "en") else "ru"


def resolve_repo_dir(anchor_file: str | pathlib.Path | None = None) -> pathlib.Path | None:
    """Locate the shytokryto git checkout if running alongside or configured via SHYTOKRYTO_REPO."""
    env_dir = (os.environ.get("SHYTOKRYTO_REPO") or "").strip()
    if env_dir and pathlib.Path(env_dir, "scripts/build.py").exists():
        return pathlib.Path(env_dir)
    if anchor_file:
        here = pathlib.Path(anchor_file).resolve().parent.parent
        if (here / "scripts/build.py").exists():
            return here
    common_parent = pathlib.Path(__file__).resolve().parent.parent
    if (common_parent / "scripts/build.py").exists():
        return common_parent
    cand = pathlib.Path.home() / "shytokryto"
    if (cand / "scripts/build.py").exists():
        return cand
    return None


def find_runtime_script(
    repo_rel: str,
    flat_name: str,
    anchor_file: str | pathlib.Path | None = None,
) -> pathlib.Path:
    """Resolve a companion script across repo checkout, SUPPORT_DIR, and .app Resources."""
    repo = resolve_repo_dir(anchor_file)
    here = pathlib.Path(anchor_file or __file__).resolve().parent
    cands = []
    if repo:
        cands.append(repo / repo_rel)
    cands.extend([
        here.parent / repo_rel,
        here / flat_name,
        SUPPORT_DIR / flat_name,
        pathlib.Path("/Applications/shytokryto.app/Contents/Resources") / flat_name,
        pathlib.Path.home() / "Applications/shytokryto.app/Contents/Resources" / flat_name,
    ])
    for cand in cands:
        if cand.exists():
            return cand
    return SUPPORT_DIR / flat_name


def wake_daemon() -> None:
    """Signal shytokryto-cored.sh via non-blocking FIFO without spawning extra processes."""
    if not WAKEUP_PIPE.exists():
        return
    try:
        fd = os.open(str(WAKEUP_PIPE), os.O_WRONLY | os.O_NONBLOCK)
        try:
            os.write(fd, b"wake\n")
        finally:
            os.close(fd)
    except Exception:
        pass


def atomic_write_bytes(path: pathlib.Path, data: bytes, mode: int = 0o600) -> None:
    """Atomically write bytes via temp sibling + fchmod + os.replace."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.parent in (SUPPORT_DIR, BACKUPS_DIR, CONFIG_DIR):
        try:
            os.chmod(path.parent, 0o700)
        except OSError:
            pass
    tmp = path.with_name(f".{path.name}.{os.getpid()}.tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
    try:
        view = memoryview(data)
        total = 0
        while total < len(view):
            written = os.write(fd, view[total:])
            if written <= 0:
                raise OSError("short write")
            total += written
        os.fchmod(fd, mode)
    except Exception:
        os.close(fd)
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass
        raise
    else:
        os.close(fd)
    try:
        os.replace(tmp, path)
        os.chmod(path, mode)
    except Exception:
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass
        raise


def atomic_write_text(path: pathlib.Path, text: str, mode: int = 0o600) -> None:
    atomic_write_bytes(path, text.encode("utf-8"), mode=mode)


def atomic_write_json(path: pathlib.Path, obj, indent: int = 2, sort_keys: bool = True, mode: int = 0o600) -> None:
    text = json.dumps(obj, ensure_ascii=False, indent=indent, sort_keys=sort_keys) + "\n"
    atomic_write_bytes(path, text.encode("utf-8"), mode=mode)


def atomic_copy_file(src: pathlib.Path, dst: pathlib.Path, mode: int = 0o600) -> None:
    atomic_write_bytes(dst, src.read_bytes(), mode=mode)


@contextlib.contextmanager
def file_lock(lock_path: pathlib.Path, exclusive: bool = True):
    """Advisory flock context manager matching Swift SecretsVault.withFileLock."""
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    fd = os.open(str(lock_path), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        try:
            os.fchmod(fd, 0o600)
        except Exception:
            pass
        fcntl.flock(fd, fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH)
        yield
    finally:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except Exception:
            pass
        os.close(fd)


@contextlib.contextmanager
def secrets_lock():
    """Coordinates read/write access to secrets_runtime.json with SecretsVault.swift."""
    with file_lock(SUPPORT_DIR / "secrets.lock", exclusive=True):
        yield


@contextlib.contextmanager
def config_state_lock(exclusive: bool = False):
    """Coordinates read/write access to config_state.json with ConfigStore.swift."""
    with file_lock(SUPPORT_DIR / "config_state.lock", exclusive=exclusive):
        yield


@contextlib.contextmanager
def desired_lock(exclusive: bool = True):
    """Coordinates read/write access to desired.json across daemons, CLI, and MenubarApp."""
    if not CTL_DIR.exists() or not os.access(str(CTL_DIR), os.W_OK):
        yield
        return
    with file_lock(CTL_DIR / "desired.lock", exclusive=exclusive):
        yield


def ssh_env(base_env: dict[str, str] | None = None) -> dict[str, str]:
    """Return environment stripped of SSH agent sockets so only local identity files are used."""
    env = dict(os.environ if base_env is None else base_env)
    env.pop("SSH_AUTH_SOCK", None)
    env.pop("SSH_AGENT_PID", None)
    return env


def ssh_mux_opts() -> list[str]:
    """OpenSSH ControlMaster options preventing sshd rate-limit lockouts on repeated CLI probes."""
    ctrl_dir = f"/tmp/shytokryto-ssh-{os.getuid()}"
    try:
        os.makedirs(ctrl_dir, mode=0o700, exist_ok=True)
        os.chmod(ctrl_dir, 0o700)
    except OSError:
        pass
    return [
        "-o", "ControlMaster=auto",
        "-o", "ControlPersist=45s",
        "-o", f"ControlPath={ctrl_dir}/%C",
    ]


def normalize_portable_ssh_key_path(raw: str) -> str:
    """Normalize macOS /Users/<name>/... paths into portable ~/... notation for backups."""
    trimmed = str(raw or "").strip()
    if not trimmed:
        return ""
    if trimmed.startswith("/Users/"):
        parts = [p for p in trimmed.split("/") if p]
        if len(parts) >= 3:
            return "~/" + "/".join(parts[2:])
        if len(parts) == 2:
            return "~"
    return trimmed


def _ssh_home_dir() -> pathlib.Path:
    if _SANDBOX_DIR:
        sand = pathlib.Path(_SANDBOX_DIR)
        sand_home = sand / "home"
        if sand_home.is_dir():
            return sand_home
        return sand
    return pathlib.Path.home()


def has_defined_ssh_host_alias(alias: str) -> bool:
    """Check whether ~/.ssh/config defines an exact Host entry matching `alias`."""
    cfg_p = _ssh_home_dir() / ".ssh/config"
    if not cfg_p.exists():
        return False
    low = str(alias or "").strip().lower()
    if not low:
        return False
    for raw_line in cfg_p.read_text(encoding="utf-8", errors="ignore").splitlines():
        trimmed = raw_line.strip()
        if not trimmed or trimmed.startswith("#"):
            continue
        parts = trimmed.replace("=", " ").split()
        if len(parts) >= 2 and parts[0].lower() == "host":
            for pat in parts[1:]:
                p = pat.strip('"')
                if "*" not in p and "?" not in p and not p.startswith("!") and p.lower() == low:
                    return True
    return False


def resolve_local_ssh_key_path(ssh_key: str, ssh_target: str = "") -> tuple[str, str]:
    """Locate an existing local SSH private key matching `ssh_key`, ~/.ssh/config, or default key paths."""
    norm = normalize_portable_ssh_key_path(ssh_key)
    if norm:
        exp = str(_ssh_home_dir() / norm[2:]) if (_IS_SANDBOXED and norm.startswith("~/")) else os.path.expanduser(norm)
        if os.path.exists(exp):
            return norm, exp

    target_host = str(ssh_target or "").strip()
    if "@" in target_host:
        target_host = target_host.rsplit("@", 1)[1]
    if ":" in target_host:
        target_host = target_host.split(":", 1)[0]

    cfg_p = _ssh_home_dir() / ".ssh/config"
    if cfg_p.exists():
        block_matches = not bool(target_host)
        for raw_line in cfg_p.read_text(encoding="utf-8", errors="ignore").splitlines():
            trimmed = raw_line.strip()
            if not trimmed or trimmed.startswith("#"):
                continue
            parts = trimmed.replace("=", " ").split(None, 1)
            if len(parts) < 2:
                continue
            key = parts[0].lower()
            rest = parts[1].strip().strip('"')
            if key == "host":
                pats = rest.split()
                if not target_host:
                    block_matches = "*" in pats
                else:
                    positives = []
                    negated = False
                    for p in pats:
                        if p.startswith("!"):
                            if fnmatch.fnmatchcase(target_host, p[1:]):
                                negated = True
                        else:
                            positives.append(p)
                    block_matches = (not negated) and any(fnmatch.fnmatchcase(target_host, p) for p in positives)
            elif key == "match":
                block_matches = False
            elif block_matches and key == "identityfile" and rest:
                exp = str(_ssh_home_dir() / rest[2:]) if (_IS_SANDBOXED and rest.startswith("~/")) else os.path.expanduser(rest)
                if os.path.exists(exp):
                    return normalize_portable_ssh_key_path(rest), exp

    for cand in ("~/.ssh/id_ed25519", "~/.ssh/id_rsa", "~/.ssh/id_ecdsa"):
        exp = str(_ssh_home_dir() / cand[2:]) if _IS_SANDBOXED else os.path.expanduser(cand)
        if os.path.exists(exp):
            return cand, exp
    return "", ""


def append_ssh_key_if_exists(cmd: list[str], ssh_key: str, ssh_target: str = "") -> None:
    """Enforce IdentityAgent=none / IdentitiesOnly=yes and attach local -i identity file."""
    cmd.extend(["-o", "IdentityAgent=none", "-o", "IdentitiesOnly=yes"])
    _, exp = resolve_local_ssh_key_path(ssh_key, ssh_target=ssh_target)
    if exp:
        cmd.extend(["-i", exp])


EXT_TIMEZONE = "kcabmhnajflfolhelachlflngdbfhboe"
EXT_UBLOCK_LITE = "ddkjiahejlhfcafbddmgiahcphecmpfh"
EXT_WEBRTC = "eiadekoaikejlgdbkbdfeijglgfdalml"


def effective_user_home(home_dir: pathlib.Path | str | None = None) -> pathlib.Path:
    """Return home directory respecting SHYTOKRYTO_SANDBOX_DIR without mutating real HOME."""
    if home_dir is not None:
        return pathlib.Path(home_dir)
    if _SANDBOX_DIR and pathlib.Path.home().resolve() == _REAL_HOME:
        return pathlib.Path(_SANDBOX_DIR) / "home"
    return pathlib.Path.home()


def detect_chromium_support_path(
    bundle_id: str,
    app_name: str = "",
    home_dir: pathlib.Path | str | None = None,
) -> str | None:
    """Locate a Chromium browser's profile data directory in ~/Library/Application Support."""
    app_support = effective_user_home(home_dir) / "Library/Application Support"
    bid_low = str(bundle_id or "").strip().lower()
    known_map = (
        ("com.google.chrome.canary", "Google/Chrome Canary"),
        ("com.google.chrome.beta", "Google/Chrome Beta"),
        ("com.google.chrome", "Google/Chrome"),
        ("com.brave.browser.beta", "BraveSoftware/Brave-Browser-Beta"),
        ("com.brave.browser.nightly", "BraveSoftware/Brave-Browser-Nightly"),
        ("com.brave.browser", "BraveSoftware/Brave-Browser"),
        ("com.microsoft.edgemac", "Microsoft Edge"),
        ("com.vivaldi.vivaldi", "Vivaldi"),
        ("org.chromium.chromium", "Chromium"),
        ("company.thebrowser.browser", "Arc/User Data"),
        ("company.thebrowser.dia", "Dia/User Data"),
        ("ai.perplexity.comet", "Comet"),
        ("com.operasoftware.opera", "com.operasoftware.Opera"),
    )
    for prefix, rel in known_map:
        if bid_low == prefix or bid_low.startswith(prefix + "."):
            cand = app_support / rel
            if cand.exists() or bid_low in ("com.google.chrome", "com.brave.browser"):
                return str(cand)

    clean_app = str(app_name or "").lower().replace(" browser", "").replace(" ", "")
    bid_tail = bid_low.split(".")[-1] if bid_low else ""
    if app_name:
        direct = app_support / app_name
        if (direct / "Local State").exists():
            return str(direct)
        if (direct / "User Data/Local State").exists():
            return str(direct / "User Data")
    if app_support.is_dir():
        try:
            for d1 in sorted(app_support.iterdir()):
                if not d1.is_dir() or d1.name.startswith("."):
                    continue
                n1 = d1.name.lower().replace(" ", "")
                matches1 = (clean_app and (n1 in clean_app or clean_app in n1)) or (len(bid_tail) > 2 and bid_tail in n1)
                if not matches1:
                    continue
                if (d1 / "Local State").exists():
                    return str(d1)
                try:
                    for d2 in sorted(d1.iterdir()):
                        if d2.is_dir() and (d2 / "Local State").exists():
                            return str(d2)
                except OSError:
                    pass
        except OSError:
            pass
    return None


def detect_installed_browsers(
    app_roots: list[pathlib.Path | str] | None = None,
    home_dir: pathlib.Path | str | None = None,
) -> list[dict[str, str | None]]:
    """Detect installed third-party Chromium/Gecko browsers on macOS cleanly without Electron apps."""
    eff_home = effective_user_home(home_dir)
    roots = [pathlib.Path(r) for r in app_roots] if app_roots is not None else [
        pathlib.Path("/Applications"),
        eff_home / "Applications",
    ]
    found: list[dict[str, str | None]] = []
    seen: set[str] = set()
    for root in roots:
        if not root.is_dir():
            continue
        try:
            entries = sorted(root.iterdir(), key=lambda p: p.name.lower())
        except OSError:
            continue
        for app in entries:
            if app.suffix != ".app" or not app.is_dir():
                continue
            plist_p = app / "Contents/Info.plist"
            if not plist_p.exists():
                continue
            try:
                with open(plist_p, "rb") as fh:
                    info = plistlib.load(fh)
            except Exception:
                continue
            bid = str(info.get("CFBundleIdentifier") or "").strip()
            if not bid or bid in seen or bid == "com.apple.Safari":
                continue
            schemes: list[str] = []
            for ut in (info.get("CFBundleURLTypes") or []):
                if isinstance(ut, dict):
                    schemes.extend(str(s).lower() for s in (ut.get("CFBundleURLSchemes") or []))
            if "https" not in schemes:
                continue
            contents = app / "Contents"
            engine = None
            if any((contents / m).exists() for m in ("MacOS/XUL", "MacOS/libxul.dylib", "Resources/omni.ja")):
                engine = "Gecko"
            else:
                fw_dir = contents / "Frameworks"
                if fw_dir.is_dir():
                    try:
                        fws = list(fw_dir.iterdir())
                    except OSError:
                        fws = []
                    if any("electron framework" in x.name.lower() for x in fws):
                        continue
                    for x in fws:
                        if x.suffix != ".framework":
                            continue
                        low_x = x.name.lower()
                        if "chromium" in low_x or "chrome" in low_x:
                            engine = "Chromium"
                            break
                        for rd in (x / "Resources", x / "Versions/Current/Resources"):
                            if (rd / "icudtl.dat").exists() or (rd / "chrome_100_percent.pak").exists() or (rd / "resources.pak").exists():
                                engine = "Chromium"
                                break
                            if rd.is_dir():
                                try:
                                    if any(rf.name.startswith("v8_context_snapshot") or rf.suffix == ".pak" for rf in rd.iterdir()):
                                        engine = "Chromium"
                                        break
                                except OSError:
                                    pass
                        if engine:
                            break
                if not engine and (
                    (contents / "Resources/icudtl.dat").exists()
                    or (contents / "Resources/chrome_100_percent.pak").exists()
                ):
                    engine = "Chromium"
            if engine:
                seen.add(bid)
                name = str(info.get("CFBundleDisplayName") or info.get("CFBundleName") or app.stem).strip()
                sp = detect_chromium_support_path(bid, app_name=name, home_dir=eff_home) if engine == "Chromium" else None
                found.append({
                    "name": name,
                    "id": bid,
                    "engine": engine,
                    "app_path": str(app),
                    "support_path": sp,
                })
    return found


def _mcp_client_specs(eff_home: pathlib.Path) -> list[dict[str, object]]:
    return [
        {
            "id": "claude-desktop",
            "name": "Claude Desktop",
            "format": "json",
            "config_path": eff_home / "Library/Application Support/Claude/claude_desktop_config.json",
            "detect_dirs": [eff_home / "Library/Application Support/Claude", pathlib.Path("/Applications/Claude.app")],
        },
        {
            "id": "claude-code",
            "name": "Claude Code",
            "format": "json",
            "config_path": eff_home / ".claude.json",
            "detect_dirs": [eff_home / ".claude"],
            "detect_bins": ["claude"],
        },
        {
            "id": "grok-build",
            "name": "Grok Build",
            "format": "json",
            "config_path": eff_home / ".cursor/mcp.json",
            "detect_dirs": [
                eff_home / ".cursor",
                eff_home / ".grok",
                pathlib.Path("/Applications/Grok Build.app"),
                pathlib.Path("/Applications/GrokBuild.app"),
                pathlib.Path("/Applications/Cursor.app"),
            ],
            "detect_bins": ["grok", "cursor"],
        },
        {
            "id": "antigravity",
            "name": "Antigravity",
            "format": "json",
            "config_path": eff_home / ".gemini/config/mcp_config.json",
            "legacy_config_paths": [eff_home / ".gemini/antigravity/mcp_config.json"],
            "detect_dirs": [
                eff_home / ".gemini/config",
                eff_home / ".gemini/antigravity",
                pathlib.Path("/Applications/Antigravity.app"),
            ],
            "detect_bins": ["agy"],
        },
        {
            "id": "codex",
            "name": "Codex CLI",
            "format": "toml",
            "config_path": eff_home / ".codex/config.toml",
            "detect_dirs": [eff_home / ".codex"],
            "detect_bins": ["codex"],
        },
        {
            "id": "qwen-code",
            "name": "Qwen Code",
            "format": "json",
            "config_path": eff_home / ".qwen/settings.json",
            "detect_dirs": [eff_home / ".qwen"],
            "detect_bins": ["qwen"],
        },
    ]


def _remove_shytokryto_from_json_mcp_file(cfg_p: pathlib.Path) -> bool:
    """Remove only the `shytokryto` entry from `mcpServers` in a JSON config, preserving sibling keys."""
    if not cfg_p.exists():
        return False
    try:
        raw = cfg_p.read_text(encoding="utf-8", errors="ignore").strip()
        if not raw:
            return False
        doc = json.loads(raw)
        if not isinstance(doc, dict):
            return False
        servers = doc.get("mcpServers")
        if not isinstance(servers, dict) or "shytokryto" not in servers:
            return False
        import stat as _stat
        out_mode = _stat.S_IMODE(cfg_p.stat().st_mode) & 0o644
        servers.pop("shytokryto", None)
        doc["mcpServers"] = servers
        atomic_write_json(cfg_p, doc, indent=2, sort_keys=False, mode=out_mode)
        return True
    except Exception:
        return False


def _is_mcp_entry_connected(spec: dict[str, object]) -> bool:
    cfg_p = pathlib.Path(spec["config_path"])  # type: ignore[arg-type]
    if not cfg_p.exists():
        return False
    try:
        raw = cfg_p.read_text(encoding="utf-8", errors="ignore")
        if spec["format"] == "toml":
            if tomllib is not None:
                doc = tomllib.loads(raw)
                servers = doc.get("mcp_servers")
                return isinstance(servers, dict) and isinstance(servers.get("shytokryto"), dict)
            return bool(re.search(r"(?m)^\[mcp_servers\.shytokryto\]\s*$", raw))
        doc = json.loads(raw)
        if not isinstance(doc, dict):
            return False
        servers = doc.get("mcpServers")
        return isinstance(servers, dict) and isinstance(servers.get("shytokryto"), dict)
    except Exception:
        return False


def build_cli_launcher_script(cli_target: pathlib.Path) -> str:
    """Return a zero-overhead POSIX shell wrapper resolving a working Python 3.9+ interpreter."""
    quoted_cli = shlex.quote(str(cli_target))
    return (
        "#!/bin/sh\n"
        f"CLI_PY={quoted_cli}\n"
        "for _py in \\\n"
        "  /opt/homebrew/bin/python3 \\\n"
        "  /usr/local/bin/python3 \\\n"
        "  /Library/Frameworks/Python.framework/Versions/Current/bin/python3 \\\n"
        "  /Library/Frameworks/Python.framework/Versions/3.*/bin/python3\n"
        "do\n"
        '  if [ -x "$_py" ]; then\n'
        '    exec "$_py" "$CLI_PY" "$@"\n'
        "  fi\n"
        "done\n"
        'if [ -x /usr/bin/python3 ] && { [ "$(uname -s)" != "Darwin" ] || [ -d /Library/Developer/CommandLineTools/usr/bin ] || xcode-select -p >/dev/null 2>&1; }; then\n'
        '  exec /usr/bin/python3 "$CLI_PY" "$@"\n'
        "fi\n"
        '_py="$(command -v python3 2>/dev/null || true)"\n'
        'if [ -n "$_py" ] && { [ "$_py" != "/usr/bin/python3" ] || [ "$(uname -s)" != "Darwin" ]; } && [ -x "$_py" ]; then\n'
        '  exec "$_py" "$CLI_PY" "$@"\n'
        "fi\n"
        "printf 'Error: Python 3.9+ not found (install Apple Command Line Tools: xcode-select --install, or brew install python).\\n' >&2\n"
        "exit 127\n"
    )


def inspect_cli_and_mcp(home_dir: pathlib.Path | str | None = None) -> dict[str, object]:
    """Return CLI installation status (~/.local/bin/shytokryto + ~/.zshrc PATH) and MCP client statuses."""
    eff_home = effective_user_home(home_dir)
    launcher = eff_home / ".local/bin/shytokryto"
    launcher_exists = launcher.exists() or launcher.is_symlink()
    mcp_helper_ok = False
    if launcher.exists() and os.access(str(launcher), os.X_OK):
        try:
            if launcher.is_symlink():
                mcp_helper_ok = (launcher.resolve().parent / "shytokryto_mcp.py").is_file()
            elif launcher.is_file():
                ltxt = launcher.read_text(encoding="utf-8", errors="ignore")
                m_cli = re.search(r"^CLI_PY=(.+)$", ltxt, re.MULTILINE)
                if m_cli:
                    cli_ref = pathlib.Path(shlex.split(m_cli.group(1))[0])
                    mcp_helper_ok = cli_ref.is_file() and (cli_ref.parent / "shytokryto_mcp.py").is_file()
                else:
                    mcp_helper_ok = ("cli.py" in ltxt) and (SUPPORT_DIR / "shytokryto_mcp.py").is_file()
        except Exception:
            mcp_helper_ok = False
    launcher_ok = launcher.exists() and os.access(str(launcher), os.X_OK) and mcp_helper_ok
    zshrc = eff_home / ".zshrc"
    ztxt = zshrc.read_text(encoding="utf-8", errors="ignore") if zshrc.exists() else ""
    path_ok = (".local/bin" in ztxt) or (str(launcher.parent) in os.environ.get("PATH", "").split(":"))

    clients: list[dict[str, object]] = []
    for spec in _mcp_client_specs(eff_home):
        cfg_p = pathlib.Path(spec["config_path"])  # type: ignore[arg-type]
        connected = _is_mcp_entry_connected(spec)
        detected = connected or cfg_p.exists() or any(
            (not (_IS_SANDBOXED and str(d).startswith("/Applications/"))) and pathlib.Path(d).exists()
            for d in (spec.get("detect_dirs") or [])  # type: ignore[arg-type]
        ) or (
            not _IS_SANDBOXED
            and any(bool(shutil.which(b)) for b in (spec.get("detect_bins") or []))  # type: ignore[arg-type]
        )
        clients.append({
            "id": spec["id"],
            "name": spec["name"],
            "configPath": str(cfg_p),
            "detected": bool(detected),
            "connected": bool(connected),
        })

    return {
        "cliInstalled": bool(launcher_ok),
        "launcherExists": bool(launcher_exists),
        "launcherPath": str(launcher),
        "pathConfigured": bool(path_ok),
        "clients": clients,
    }


def install_cli_launcher_and_path(
    anchor_file: str | pathlib.Path | None = None,
    home_dir: pathlib.Path | str | None = None,
) -> dict[str, object]:
    """Install/repair ~/.local/bin/shytokryto and ensure ~/.local/bin is on PATH in ~/.zshrc."""
    eff_home = effective_user_home(home_dir)
    cli_src = find_runtime_script("cli/shytokryto.py", "cli.py", anchor_file=anchor_file)
    if not cli_src.exists():
        raise FileNotFoundError(f"cli script not found: {cli_src}")
    cli_target = SUPPORT_DIR / "cli.py"
    SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(SUPPORT_DIR, 0o700)
    except OSError:
        pass
    if cli_src.resolve() != cli_target.resolve():
        if not cli_target.exists() or cli_src.is_file():
            atomic_copy_file(cli_src, cli_target, mode=0o755)
    else:
        try:
            os.chmod(cli_target, 0o755)
        except OSError:
            pass

    runtime_siblings = (
        ("shytokryto_mcp.py", ("cli/shytokryto_mcp.py", "shytokryto_mcp.py"), 0o755),
        ("diag.py", ("cli/diag.py", "diag.py"), 0o755),
        ("apply.py", ("cli/apply.py", "apply.py"), 0o755),
        ("rules_sync.py", ("cli/rules_sync.py", "rules_sync.py"), 0o755),
        ("subgen.py", ("vps/shytokryto-subgen.py", "subgen.py"), 0o755),
        ("_common.py", ("cli/_common.py", "_common.py"), 0o644),
        ("vps_ops.py", ("vps/vps_ops.py", "vps_ops.py"), 0o644),
        ("VERSION", ("VERSION", "VERSION"), 0o644),
        ("99-shytokryto.conf", ("vps/99-shytokryto.conf", "99-shytokryto.conf"), 0o644),
    )
    cli_parent = cli_src.resolve().parent
    for dst_name, rel_pair, fmode in runtime_siblings:
        dst_p = SUPPORT_DIR / dst_name
        direct_sib = cli_parent / dst_name
        src_p: pathlib.Path | None = direct_sib if direct_sib.is_file() else None
        if src_p is None:
            try:
                cand = find_runtime_script(rel_pair[0], rel_pair[1], anchor_file=anchor_file)
                if cand.is_file():
                    src_p = cand
            except FileNotFoundError:
                src_p = None
        if src_p is not None and src_p.resolve() != dst_p.resolve():
            atomic_copy_file(src_p, dst_p, mode=fmode)

    bin_dir = eff_home / ".local/bin"
    bin_dir.mkdir(parents=True, exist_ok=True)
    launcher = bin_dir / "shytokryto"
    if launcher.is_symlink() or launcher.exists():
        launcher.unlink()
    atomic_write_text(launcher, build_cli_launcher_script(cli_target), mode=0o755)

    zshrc = eff_home / ".zshrc"
    ztxt = zshrc.read_text(encoding="utf-8", errors="ignore") if zshrc.exists() else ""
    if ".local/bin" not in ztxt:
        addition = 'export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:$HOME/.local/bin:$PATH"\n'
        new_ztxt = (ztxt.rstrip("\n") + "\n\n" + addition) if ztxt.strip() else addition
        atomic_write_text(zshrc, new_ztxt, mode=0o644)

    return inspect_cli_and_mcp(home_dir=eff_home)


def configure_mcp_client(
    client_id: str,
    connect: bool,
    home_dir: pathlib.Path | str | None = None,
) -> dict[str, object]:
    """Connect or disconnect `shytokryto` MCP entry in a supported AI client config without overwriting siblings."""
    eff_home = effective_user_home(home_dir)
    cid = str(client_id or "").strip().lower()
    alias_map = {
        "cursor": "grok-build",
        "agy": "antigravity",
        "gemini": "antigravity",
        "gemini-cli": "antigravity",
        "qwen": "qwen-code",
    }
    cid = alias_map.get(cid, cid)
    spec = next((s for s in _mcp_client_specs(eff_home) if s["id"] == cid), None)
    if spec is None:
        allowed = ", ".join(str(s["id"]) for s in _mcp_client_specs(eff_home))
        raise ValueError(f"Unknown MCP client '{client_id}'. Available: {allowed}")

    cfg_p = pathlib.Path(spec["config_path"])  # type: ignore[arg-type]
    shytokryto_cmd = str(eff_home / ".local/bin/shytokryto")
    entry_payload = {"command": shytokryto_cmd, "args": ["mcp"]}
    import stat as _stat
    out_mode = (_stat.S_IMODE(cfg_p.stat().st_mode) & 0o644) if cfg_p.exists() else 0o600

    if spec["format"] == "toml":
        raw = cfg_p.read_text(encoding="utf-8", errors="ignore") if cfg_p.exists() else ""
        cleaned = re.sub(
            r"(?ms)^\[mcp_servers\.shytokryto(?:\.[^\]]+)?\][ \t]*(?:\r?\n|\Z).*?(?=^\[|\Z)",
            "",
            raw,
        ).rstrip()
        if connect:
            section = f'[mcp_servers.shytokryto]\ncommand = {json.dumps(shytokryto_cmd)}\nargs = ["mcp"]\n'
            new_raw = (cleaned + "\n\n" + section) if cleaned else section
            atomic_write_text(cfg_p, new_raw, mode=out_mode)
        elif cfg_p.exists():
            atomic_write_text(cfg_p, (cleaned + "\n") if cleaned else "", mode=out_mode)
    else:
        doc: dict[str, object] = {}
        if cfg_p.exists():
            raw = cfg_p.read_text(encoding="utf-8", errors="ignore").strip()
            if raw:
                loaded = json.loads(raw)
                if not isinstance(loaded, dict):
                    raise ValueError(f"Invalid JSON root in {cfg_p}")
                doc = loaded
        servers = doc.get("mcpServers")
        if not isinstance(servers, dict):
            servers = {}
        if connect:
            servers["shytokryto"] = entry_payload
            doc["mcpServers"] = servers
            atomic_write_json(cfg_p, doc, indent=2, sort_keys=False, mode=out_mode)
        elif cfg_p.exists():
            servers.pop("shytokryto", None)
            doc["mcpServers"] = servers
            atomic_write_json(cfg_p, doc, indent=2, sort_keys=False, mode=out_mode)
        for leg_p in (spec.get("legacy_config_paths") or []):  # type: ignore[attr-defined]
            _remove_shytokryto_from_json_mcp_file(pathlib.Path(leg_p))

    return inspect_cli_and_mcp(home_dir=eff_home)


def disconnect_all_mcp_clients(home_dir: pathlib.Path | str | None = None) -> dict[str, object]:
    """Disconnect `shytokryto` MCP entries from all supported and legacy AI client configs."""
    eff_home = effective_user_home(home_dir)
    for spec in _mcp_client_specs(eff_home):
        try:
            configure_mcp_client(str(spec["id"]), connect=False, home_dir=eff_home)
        except Exception:
            pass
    _remove_shytokryto_from_json_mcp_file(eff_home / ".gemini/settings.json")
    return inspect_cli_and_mcp(home_dir=eff_home)


def find_docs_dir(
    lang: str = "ru",
    anchor_file: str | pathlib.Path | None = None,
) -> pathlib.Path | None:
    """Resolve the bilingual built-in guides directory (repo docs/ or .app Resources/docs)."""
    repo = resolve_repo_dir(anchor_file)
    here = pathlib.Path(anchor_file or __file__).resolve().parent
    roots: list[pathlib.Path] = []
    if repo:
        roots.append(repo / "docs")
    roots.extend([
        here / "docs",
        here.parent / "docs",
        pathlib.Path("/Applications/shytokryto.app/Contents/Resources/docs"),
        pathlib.Path.home() / "Applications/shytokryto.app/Contents/Resources/docs",
    ])
    root_dir = next((r for r in roots if r.is_dir() and any(r.glob("*.md"))), None)
    if root_dir is None:
        return None
    if str(lang or "ru").strip().lower() == "en":
        en_dir = root_dir / "en"
        if en_dir.is_dir() and any(en_dir.glob("*.md")):
            return en_dir
    return root_dir


def _extract_doc_title(md_path: pathlib.Path) -> str:
    try:
        for line in md_path.read_text(encoding="utf-8", errors="ignore").splitlines():
            s = line.strip()
            if s.startswith("# "):
                return s[2:].strip()
    except OSError:
        pass
    return md_path.stem


def list_docs_guides(
    lang: str = "ru",
    anchor_file: str | pathlib.Path | None = None,
) -> list[dict[str, object]]:
    """Return ordered metadata for built-in guides (00..12.md)."""
    docs_dir = find_docs_dir(lang=lang, anchor_file=anchor_file)
    if docs_dir is None:
        return []
    out: list[dict[str, object]] = []
    for p in sorted(docs_dir.glob("*.md"), key=lambda x: x.name):
        if not p.is_file():
            continue
        m = re.match(r"^(\d+)-", p.name)
        num = m.group(1) if m else ""
        try:
            sz = len(p.read_text(encoding="utf-8", errors="ignore"))
        except OSError:
            sz = 0
        out.append({
            "id": p.name,
            "num": num,
            "title": _extract_doc_title(p),
            "sizeChars": sz,
        })
    return out


def read_docs_guide(
    page: str,
    lang: str = "ru",
    anchor_file: str | pathlib.Path | None = None,
) -> dict[str, object]:
    """Read a built-in guide by filename, stem, or number (strictly allowlisted, no path traversal)."""
    raw = str(page or "").strip()
    if not raw or ".." in raw or "/" in raw or "\\" in raw or "\x00" in raw:
        raise ValueError(f"Invalid guide identifier: {page!r}")
    docs_dir = find_docs_dir(lang=lang, anchor_file=anchor_file)
    if docs_dir is None:
        raise FileNotFoundError("Documentation directory not found")
    files = [p for p in sorted(docs_dir.glob("*.md"), key=lambda x: x.name) if p.is_file()]
    ql = raw.lower()
    ql_num = f"{int(ql):02d}" if ql.isdigit() else ql
    match = next(
        (
            p for p in files
            if p.name.lower() == ql
            or p.stem.lower() == ql
            or p.name.lower().startswith(ql_num + "-")
        ),
        None,
    )
    if match is None:
        avail = ", ".join(p.name for p in files)
        raise FileNotFoundError(f"Guide '{page}' not found. Available: {avail}")
    content = match.read_text(encoding="utf-8")
    return {
        "id": match.name,
        "lang": "en" if str(lang or "").strip().lower() == "en" else "ru",
        "title": _extract_doc_title(match),
        "content": content,
    }


def search_docs_guides(
    query: str,
    lang: str = "ru",
    anchor_file: str | pathlib.Path | None = None,
    limit: int = 20,
) -> list[dict[str, object]]:
    """Case-insensitive search across all built-in guides returning matching lines and context."""
    q = str(query or "").strip()
    if not q:
        raise ValueError("Search query must not be empty")
    docs_dir = find_docs_dir(lang=lang, anchor_file=anchor_file)
    if docs_dir is None:
        return []
    ql = q.lower()
    lim = max(1, min(int(limit), 50))
    results: list[dict[str, object]] = []
    for p in sorted(docs_dir.glob("*.md"), key=lambda x: x.name):
        if not p.is_file():
            continue
        title = _extract_doc_title(p)
        try:
            lines = p.read_text(encoding="utf-8", errors="ignore").splitlines()
        except OSError:
            continue
        for idx, line in enumerate(lines, 1):
            if ql in line.lower():
                snip = line.strip()
                if len(snip) > 220:
                    snip = snip[:217] + "..."
                results.append({
                    "page": p.name,
                    "title": title,
                    "line": idx,
                    "snippet": snip,
                })
                if len(results) >= lim:
                    return results
    return results


_THIRD_PARTY_VPN_PROCS: tuple[tuple[str, str], ...] = (
    ("amneziavpn", "AmneziaVPN"),
    ("outline", "Outline"),
    ("hiddify", "Hiddify"),
    ("nekoray", "Nekoray"),
    ("nekobox", "NekoBox"),
    ("v2rayn", "v2rayN"),
    ("v2rayu", "v2rayU"),
    ("wireguard", "WireGuard"),
    ("tailscale", "Tailscale"),
    ("tailscaled", "Tailscale"),
    ("mullvad vpn", "Mullvad VPN"),
    ("mullvad-daemon", "Mullvad VPN"),
    ("protonvpn", "ProtonVPN"),
    ("adguard vpn", "AdGuard VPN"),
    ("openvpn", "OpenVPN"),
    ("tunnelblick", "Tunnelblick"),
    ("cloudflare warp", "Cloudflare WARP"),
    ("warp-svc", "Cloudflare WARP"),
    ("blancvpn", "BlancVPN"),
    ("happ", "Happ"),
    ("karing", "Karing"),
    ("clash mi", "Clash Mi"),
    ("clashmi", "Clash Mi"),
    ("shadowrocket", "Shadowrocket"),
    ("streisand", "Streisand"),
    ("foxray", "Foxray"),
)


def detect_third_party_vpn(sandboxed: bool | None = None) -> dict[str, object]:
    """Read-only check for another active VPN (scutil/proxy/utun/process) on macOS."""
    empty: dict[str, object] = {
        "detected": False,
        "items": [],
        "networkExtensions": [],
        "processes": [],
        "interfaces": [],
        "systemProxy": [],
    }
    if _IS_SANDBOXED if sandboxed is None else bool(sandboxed):
        return empty

    ext_list: list[str] = []
    proc_list: list[str] = []
    iface_list: list[str] = []
    proxy_list: list[str] = []

    def _add_unique(dst: list[str], val: str) -> None:
        v = str(val or "").strip()
        if v and v not in dst:
            dst.append(v)

    try:
        r_nc = subprocess.run(["scutil", "--nc", "list"], capture_output=True, text=True, timeout=2)
        if r_nc.returncode == 0 and r_nc.stdout:
            for ln in r_nc.stdout.splitlines():
                if "(Connected)" in ln and "shytokryto" not in ln.lower():
                    qm = re.search(r'"([^"]+)"', ln)
                    label = qm.group(1).strip() if qm else ln.split("(Connected)")[-1].strip()
                    _add_unique(ext_list, label or "macOS VPN")
    except Exception:
        pass

    try:
        r_px = subprocess.run(["scutil", "--proxy"], capture_output=True, text=True, timeout=2)
        if r_px.returncode == 0 and r_px.stdout:
            kv: dict[str, str] = {}
            for ln in r_px.stdout.splitlines():
                m = re.match(r"^\s*([A-Za-z0-9_]+)\s*:\s*(.+?)\s*$", ln)
                if m:
                    kv[m.group(1)] = m.group(2)
            for en_k, host_k, port_k, proto in (
                ("HTTPEnable", "HTTPProxy", "HTTPPort", "HTTP"),
                ("HTTPSEnable", "HTTPSProxy", "HTTPSPort", "HTTPS"),
                ("SOCKSEnable", "SOCKSProxy", "SOCKSPort", "SOCKS"),
            ):
                if kv.get(en_k) == "1":
                    ph = kv.get(host_k, "").strip()
                    pp = kv.get(port_k, "").strip()
                    if not (ph in ("127.0.0.1", "localhost", "::1") and pp == "7890"):
                        _add_unique(proxy_list, f"{proto} {ph}:{pp}" if ph else proto)
    except Exception:
        pass

    try:
        r_if = subprocess.run(["ifconfig"], capture_output=True, text=True, timeout=2)
        if r_if.returncode == 0 and r_if.stdout:
            for m in re.finditer(r"^(utun\d+):([\s\S]*?)(?=^\S|\Z)", r_if.stdout, re.M):
                ifname, blk = m.group(1), m.group(2)
                first_ln = blk.splitlines()[0] if blk.splitlines() else ""
                if "UP" in first_ln and "RUNNING" in first_ln:
                    ipm = re.search(r"^\s+inet\s+(\d+\.\d+\.\d+\.\d+)\b", blk, re.M)
                    if ipm:
                        ip_s = ipm.group(1)
                        if not ip_s.startswith(("172.19.0.", "198.18.0.", "127.")):
                            _add_unique(iface_list, f"{ifname} ({ip_s})")
    except Exception:
        pass

    try:
        r_ps = subprocess.run(["ps", "-A", "-o", "comm="], capture_output=True, text=True, timeout=2)
        if r_ps.returncode == 0 and r_ps.stdout:
            proc_map = dict(_THIRD_PARTY_VPN_PROCS)
            for ln in r_ps.stdout.splitlines():
                raw_comm = ln.strip()
                if not raw_comm:
                    continue
                base = pathlib.Path(raw_comm).name.lower()
                if base.endswith(".app"):
                    base = base[:-4]
                if base in proc_map:
                    _add_unique(proc_list, proc_map[base])
    except Exception:
        pass

    items: list[str] = []
    for src in (ext_list, proc_list, proxy_list, iface_list):
        for val in src:
            _add_unique(items, val)

    return {
        "detected": bool(items),
        "items": items,
        "networkExtensions": ext_list,
        "processes": proc_list,
        "interfaces": iface_list,
        "systemProxy": proxy_list,
    }
