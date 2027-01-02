#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Zero-dependency local stdio MCP server for shytokryto (safe allowlisted CLI tools; never leaks secrets)."""

from __future__ import annotations

import json
import os
import pathlib
import re
import socket
import subprocess
import sys
import time
from typing import Any

_HERE = pathlib.Path(__file__).resolve().parent
if str(_HERE) not in sys.path:
    sys.path.insert(0, str(_HERE))

from _common import _IS_SANDBOXED  # noqa: E402

_SECRET_PATTERNS = (
    (re.compile(r"(?:vless|vmess|trojan|ss|hysteria2|hy2|tuic|anytls|wg|wireguard|socks5|socks|socks5h|shadowtls|shadow-tls|mieru)://[^\s\"'<>]+", re.IGNORECASE), "[REDACTED_URI]"),
    (re.compile(r"(Bearer\s+)[A-Za-z0-9._~+/=-]+", re.IGNORECASE), r"\1[REDACTED_TOKEN]"),
    (re.compile(r"/sub-[A-Za-z0-9_-]{8,}", re.IGNORECASE), "/sub-[REDACTED]"),
    (re.compile(r"(https?://)([^/\s:@]+):([^/\s@]+)@", re.IGNORECASE), r"\1[REDACTED]:[REDACTED]@"),
    (re.compile(r"(https?://)([^/\s:@]+)@", re.IGNORECASE), r"\1[REDACTED]@"),
    (re.compile(r"([?&](?:token|key|secret|password|auth|shortId|sid|pbk|uuid|access_token|api_key|pass|pwd)=)[^&\s\"']+", re.IGNORECASE), r"\1[REDACTED]"),
    (re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]{20,})\b"), "[REDACTED_GH_TOKEN]"),
)

_MAX_LSP_CONTENT_LENGTH = 16 * 1024 * 1024

_ALLOWED_RULE_TYPES = ("DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "DOMAIN-REGEX", "IP-CIDR", "PROCESS-NAME")

_ALLOWED_SET_KEYS = (
    "engine",
    "transport",
    "mode",
    "secondary-country",
    "directions",
    "forbid-direct-ru",
    "forbid-direct-by",
    "forbid-direct-az",
    "lan-bypass",
    "auto-fallback",
    "vpn-fallback-vps",
    "az-ip-lock",
    "strict-vps-ip-lock",
    "auto-refresh-sub",
    "live-ping",
    "tab-ping",
    "open-on-launch",
    "auto-generate-profile-name",
    "always-show-qr",
    "desktop-notifications",
    "in-app-notifications",
    "live-ping-interval",
    "lang",
    "menubar-tint-mode",
    "appearance",
    "presence",
    "rules-sync-hours",
)

_HOST_RE = re.compile(r"^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$")

_TOOL_DEFS: list[dict[str, Any]] = [
    {
        "name": "shytokryto_status",
        "description": "Get current shytokryto status: active core (mihomo/sing-box), TUN, Kill Switch, LuLu Firewall, active profile, and route selections (without printing secret keys).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "include_ip": {
                    "type": "boolean",
                    "description": "If true, also query public exit IPv4 (slower); defaults to false (--no-ip).",
                    "default": False,
                }
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_diag",
        "description": "Run full read-only diagnostics across LaunchDaemons, pf Kill Switch, Fake-IP/DoH, VoIP STUN, LuLu Firewall, subscriptions, browsers, and VPS SSH.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_diag_fix",
        "description": "Auto-remediate all diagnostic issues or a specific check ID/action via shytokryto diag --fix.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {
                    "type": "string",
                    "description": "Diagnostic check ID, fix action name, or 'all' (default 'all').",
                    "default": "all",
                },
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_ping",
        "description": "Measure real latencies (ms) for active route groups and 2-hop chains via the local core API.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_fix",
        "description": "Probe active routes and automatically switch failed transit channels to healthy fallback tiers.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_route_list",
        "description": "List active routing categories, presets, current selected targets, and available options.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_route_set",
        "description": "Switch a category or preset route (e.g. group='world'|'ru'|'by'|'az'|'games'|'push'|'torrents'|'manual', target='chain'|'vps'|'hy2'|'vpn-auto'|'vpn-wl'|'direct'|'reject'). Optionally persist defaults.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "group": {"type": "string", "description": "Category or preset name/alias (world, ru, by, az, games, push, torrents, manual)."},
                "target": {"type": "string", "description": "Target selector or alias (chain, vps, hy2, vpn-auto, vpn-wl, direct, reject)."},
                "save": {"type": "boolean", "description": "Also persist updated category defaults to config_state.json and regenerate configs.", "default": False},
            },
            "required": ["group", "target"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_profile_list",
        "description": "List all independent routing profiles (active flag, routing mode, enabled directions, rules count).",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_profile_use",
        "description": "Switch the active routing profile by profile name, ID, or 1-based index.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "description": "Profile name, ID, or index."},
            },
            "required": ["target"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_profile_create",
        "description": "Create a new routing profile or import non-secret settings from an existing profile (profile deletion is intentionally disabled).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["create", "import"], "default": "create"},
                "name": {"type": "string", "description": "Optional profile name when action='create' (auto-named if omitted)."},
                "mode": {"type": "string", "enum": ["dual", "vps_only", "vpn_only"], "default": "dual"},
                "source": {"type": "string", "description": "Source profile name/ID to copy settings from (required for 'import', optional '--from' for 'create')."},
                "use": {"type": "boolean", "default": False, "description": "Also activate the newly created profile."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False},
    },
    {
        "name": "shytokryto_sub_manage",
        "description": "List subscriptions (metadata only, never secret URLs), toggle enabled state, or refresh nodes.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["list", "enable", "disable", "refresh"], "default": "list"},
                "target": {"type": "string", "description": "Subscription name, ID, or 1-based index (required for enable/disable)."},
            },
            "required": ["action"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_rule_list",
        "description": "List custom routing rules in the active profile.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_rule_manage",
        "description": "Add, edit, enable, disable, or remove a custom routing rule in the active profile.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["add", "edit", "enable", "disable", "remove"]},
                "match_type": {"type": "string", "enum": list(_ALLOWED_RULE_TYPES), "description": "Rule match type (required for 'add', optional for 'edit')."},
                "value": {"type": "string", "description": "Domain, keyword, regex, IP-CIDR, or process name (required for 'add', optional for 'edit')."},
                "target": {"type": "string", "description": "Route target alias/tag (required for 'add', optional for 'edit')."},
                "note": {"type": "string", "description": "Optional note for 'add' or 'edit'."},
                "index": {"type": "integer", "minimum": 1, "description": "1-based rule index (required for edit/enable/disable/remove)."},
            },
            "required": ["action"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False},
    },
    {
        "name": "shytokryto_game_list",
        "description": "List configured Real-IP game presets and their domain sets in the active profile.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_game_manage",
        "description": "Add, edit, enable, disable, or remove a Real-IP game entry in the active profile.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["add", "edit", "enable", "disable", "remove"]},
                "target": {"type": "string", "description": "Game name or 1-based index (required for edit/enable/disable/remove)."},
                "name": {"type": "string", "description": "Game name (required for 'add', optional new name for 'edit')."},
                "domains": {"type": "string", "description": "Comma-separated domains (required for 'add', optional for 'edit')."},
            },
            "required": ["action"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": False},
    },
    {
        "name": "shytokryto_rules_sync",
        "description": "Inspect status or synchronize sanitized RU/BY/AZ rule-sets and geoip/geosite databases.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["status", "sync"], "default": "status"},
                "force": {"type": "boolean", "default": False, "description": "Force download/rebuild when action='sync'."},
                "offline": {"type": "boolean", "default": False, "description": "Use local baseline only when action='sync'."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_engine",
        "description": "Read or switch the active macOS core engine ('mihomo' or 'sing-box').",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "enum": ["mihomo", "sing-box"], "description": "Omit to read current engine; specify to switch."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_profile_edit",
        "description": "Rename an existing routing profile or inspect/link subscriptions for a profile (profile deletion stays disabled).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["rename", "subs_list", "subs_set"]},
                "target": {"type": "string", "description": "Profile name, ID, or 1-based index (optional for subs_list/subs_set; defaults to active profile)."},
                "name": {"type": "string", "description": "New profile name (required for 'rename')."},
                "subs": {"type": "string", "description": "Comma-separated subscription names/IDs/indices or 'all' (required for 'subs_set')."},
            },
            "required": ["action"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_browser",
        "description": "Inspect or configure macOS third-party browsers (Chromium/Gecko privacy policies, WebRTC protection, and extensions).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["list", "policy", "webrtc", "ext"], "default": "list"},
                "target": {"type": "string", "description": "Browser bundle ID, name, index, or 'all' (for policy/ext)."},
                "enabled": {"type": "boolean", "description": "True/False state for policy/webrtc actions, or install(true)/remove(false) for ext."},
                "ext": {"type": "string", "enum": ["tz", "ub", "rtc", "all"], "description": "Extension key for ext action ('tz'=Spoof Timezone, 'ub'=uBlock, 'rtc'=WebRTC Leak Prevent)."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_killswitch",
        "description": "Inspect or arm the strict pf Kill Switch ('status', 'on'). Turning Kill Switch OFF is restricted to CLI/GUI for host safety.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["status", "on"], "default": "status"},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_captive",
        "description": "Inspect or toggle the 5-minute Captive Wi-Fi login pause ('status', 'on', 'off').",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["status", "on", "off"], "default": "status"},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_tunnel",
        "description": "Start, reconnect, apply configs, or flush DNS cache without disabling protection ('on', 'reconnect', 'apply', 'dns-flush').",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["on", "reconnect", "apply", "dns-flush"]},
            },
            "required": ["action"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_vps_status",
        "description": "Check VPS status/health, safely update the VPS stack (3x-ui/Hysteria2/apt with automatic backup), push profile sync, or clean VPS logs without printing secrets ('status', 'check', 'update', 'sync', 'clean-logs').",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["status", "check", "update", "sync", "clean-logs"], "default": "status"},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_vps_sni_fallback",
        "description": "Inspect or toggle the optional 8444/tcp Fallback SNI listener on the personal VPS ('status', 'on', 'off').",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["status", "on", "off"], "default": "status"},
                "domain": {"type": "string", "description": "Optional SNI domain (e.g. dl.google.com)."},
                "port": {"type": "integer", "minimum": 1, "maximum": 65535, "description": "Optional TCP port (default 8444)."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_settings_get",
        "description": "Read non-secret shytokryto settings JSON (all keys or a specific key).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "key": {"type": "string", "description": "Optional setting key to read."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_settings_set",
        "description": "Update an allowlisted non-secret setting (e.g. forbid-direct-ru|by|az, transport, lan-bypass, always-show-qr, open-on-launch, menubar-tint-mode) and sync with shytokryto.app.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "key": {"type": "string", "enum": list(_ALLOWED_SET_KEYS)},
                "value": {"type": "string", "description": "New value for the setting."},
            },
            "required": ["key", "value"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_updates",
        "description": "Check available versions/updates for shytokryto.app, sing-box, mihomo, and LuLu Firewall.",
        "inputSchema": {"type": "object", "properties": {}, "additionalProperties": False},
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_update",
        "description": "Safely update a non-app dependency or rule database ('rules_sync', 'deps', 'sing-box', 'mihomo', 'lulu').",
        "inputSchema": {
            "type": "object",
            "properties": {
                "target": {"type": "string", "enum": ["rules_sync", "deps", "sing-box", "mihomo", "lulu"]},
            },
            "required": ["target"],
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_docs",
        "description": "Browse, read, or search shytokryto's 13 built-in guides (mobile clients, routers, DNS/anti-fraud, VPN provider recommendations incl. LibertyVPN & BlancVPN in guide 11, and full 34-command CLI / 31-tool MCP reference in guide 12).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["list", "read", "search"], "default": "list"},
                "page": {"type": "string", "description": "Guide filename or number for 'read' (e.g. '11', '03-mobile.md', '11-vpn-providers.md')."},
                "query": {"type": "string", "description": "Search query for 'search'."},
                "lang": {"type": "string", "enum": ["ru", "en"], "default": "ru"},
                "limit": {"type": "integer", "minimum": 1, "maximum": 50, "default": 20},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_app_ui",
        "description": "Inspect which tab, rules sub-tab, guide, or profile the user currently has open in shytokryto.app ('state'), or open/switch the window directly to a specific section ('open', e.g. 'setup' for QR codes or 'subscriptions' without exposing secrets).",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["state", "open"], "default": "state"},
                "section": {
                    "type": "string",
                    "enum": ["routes", "rules", "setup", "profileParams", "subscriptions", "vps", "diagnostics", "browsers", "settings", "docs"],
                    "description": "Target sidebar section when action='open'.",
                },
                "rules_tab": {
                    "type": "string",
                    "enum": ["games", "otherRules", "countries", "direct", "reject", "system", "push"],
                    "description": "Optional Rules sub-tab when opening Rules.",
                },
                "doc_page": {"type": "string", "description": "Optional guide filename/number when opening Guides (e.g. '11' or '03-mobile.md')."},
                "profile": {"type": "string", "description": "Optional profile name or UUID to focus in the UI editor."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": False, "destructiveHint": False, "idempotentHint": True},
    },
    {
        "name": "shytokryto_discover",
        "description": "Discover domains, ports, and macOS processes for any app, website, or game via live core connections ('connections') or v2fly/domain-list-community (1,569+ curated services) + built-in presets ('lookup' / 'search'), automatically filtering broad shared CDNs.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "action": {"type": "string", "enum": ["connections", "lookup", "search"], "default": "lookup"},
                "query": {"type": "string", "description": "Service/app/game name (for lookup/search, e.g. 'openai', 'chatgpt', 'steam', 'tinkoff') or substring filter (for connections)."},
                "watch_sec": {"type": "integer", "minimum": 0, "maximum": 10, "default": 0, "description": "Optional 0..10s live capture window for 'connections'."},
                "limit": {"type": "integer", "minimum": 1, "maximum": 200, "default": 50},
                "offline": {"type": "boolean", "default": False, "description": "Restrict lookup/search to local presets and cached catalog without remote fetch."},
            },
            "additionalProperties": False,
        },
        "annotations": {"readOnlyHint": True, "destructiveHint": False, "idempotentHint": True},
    },
]


def _read_version() -> str:
    for p in (_HERE.parent / "VERSION", _HERE / "VERSION"):
        if p.exists():
            try:
                v = p.read_text(encoding="utf-8").strip().lstrip("vV")
                if v:
                    return v
            except Exception:
                pass
    return "0.1.5"


def _find_cli_script() -> pathlib.Path:
    for cand in (_HERE / "cli.py", _HERE / "shytokryto.py"):
        if cand.exists():
            return cand
    raise FileNotFoundError("shytokryto CLI script not found next to shytokryto_mcp.py")


def _redact(text: str) -> str:
    out = text
    for pat, repl in _SECRET_PATTERNS:
        out = pat.sub(repl, out)
    return out


def _validate_pos_str(value: Any, field: str) -> str:
    if not isinstance(value, str):
        raise ValueError(f"'{field}' must be a string")
    s = value.strip()
    if not s:
        raise ValueError(f"'{field}' must not be empty")
    if s.startswith("-"):
        raise ValueError(f"'{field}' must not start with '-'")
    if "\x00" in s or "\r" in s or "\n" in s:
        raise ValueError(f"'{field}' contains invalid control characters")
    return s


def _validate_enum(value: Any, allowed: tuple[str, ...] | list[str], field: str) -> str:
    if not isinstance(value, str) or value not in allowed:
        raise ValueError(f"'{field}' must be one of: {', '.join(allowed)}")
    return value


def _validate_domain(value: Any, field: str = "domain") -> str:
    s = _validate_pos_str(value, field).lower()
    if not _HOST_RE.fullmatch(s):
        raise ValueError(f"'{field}' must be a valid domain hostname")
    return s


def _validate_domains_csv(value: Any, field: str = "domains") -> str:
    if isinstance(value, list):
        parts = [_validate_domain(x, field) for x in value]
    elif isinstance(value, str):
        parts = [_validate_domain(x, field) for x in value.split(",") if x.strip()]
    else:
        raise ValueError(f"'{field}' must be a comma-separated domain string")
    if not parts:
        raise ValueError(f"'{field}' must contain at least one domain")
    return ",".join(parts)


def _run_cli(cmd_args: list[str], timeout: int = 90) -> tuple[int, str]:
    cli_script = _find_cli_script()
    try:
        proc = subprocess.run(
            [sys.executable, str(cli_script), *cmd_args],
            env=os.environ.copy(),
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        err_msg = _redact(f"CLI command timed out after {int(exc.timeout or timeout)}s")
        return 1, json.dumps({"ok": False, "error": err_msg})
    body = (proc.stdout or "").strip()
    err = (proc.stderr or "").strip()
    combined = body if body else err
    if body and err and proc.returncode != 0:
        combined = f"{body}\n{err}"
    if not combined:
        combined = json.dumps({"ok": proc.returncode == 0, "returncode": proc.returncode})
    return proc.returncode, _redact(combined)


def _wait_core_ready(max_wait: float = 6.0) -> None:
    """Wait briefly after live tunnel/engine/profile switches so MCP returns only when utun + API 9090 are ready."""
    if _IS_SANDBOXED or (os.environ.get("SHYTOKRYTO_SANDBOX_DIR") or "").strip():
        return
    desired_p = pathlib.Path("/var/db/shytokryto/ctl/desired.json")
    status_p = pathlib.Path("/var/db/shytokryto/status.json")
    if not desired_p.exists():
        return
    try:
        desired = json.loads(desired_p.read_text(encoding="utf-8"))
        if not bool(desired.get("enabled")):
            return
        want_gen = int(desired.get("generation") or 0)
    except Exception:
        return

    deadline = time.monotonic() + max_wait
    while time.monotonic() < deadline:
        gen_ok = False
        try:
            if status_p.exists():
                st = json.loads(status_p.read_text(encoding="utf-8"))
                if bool(st.get("running")) and int(st.get("generation") or 0) >= want_gen:
                    gen_ok = True
        except Exception:
            pass
        if gen_ok:
            try:
                with socket.create_connection(("127.0.0.1", 9090), timeout=0.4):
                    return
            except OSError:
                pass
        time.sleep(0.25)


def _execute_tool(name: str, args: dict[str, Any]) -> tuple[bool, str]:
    if name == "shytokryto_status":
        cmd = ["status", "--json"]
        if not bool(args.get("include_ip", False)):
            cmd.insert(1, "--no-ip")
        rc, txt = _run_cli(cmd)
        return rc != 0, txt

    if name == "shytokryto_diag":
        rc, txt = _run_cli(["diag", "--json"])
        return rc != 0, txt

    if name == "shytokryto_diag_fix":
        tgt = _validate_pos_str(args.get("target", "all"), "target")
        if tgt.lower() == "ks_off":
            raise ValueError("Disabling Kill Switch via MCP is disabled for host safety; use CLI or shytokryto.app.")
        rc, txt = _run_cli(["diag", "--fix", tgt, "--json"])
        if rc == 0 and tgt.lower() in ("all", "core", "tun", "dns", "ks", "ks_on"):
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_ping":
        rc, txt = _run_cli(["ping", "--json"])
        return rc != 0, txt

    if name == "shytokryto_fix":
        rc, txt = _run_cli(["fix", "--json"])
        return rc != 0, txt

    if name == "shytokryto_route_list":
        rc, txt = _run_cli(["route", "list", "--json"])
        return rc != 0, txt

    if name == "shytokryto_route_set":
        grp = _validate_pos_str(args.get("group"), "group")
        tgt = _validate_pos_str(args.get("target"), "target")
        rc, txt = _run_cli(["route", "set", grp, tgt, "--json"])
        if rc != 0:
            return True, txt
        if bool(args.get("save", False)):
            rc2, txt2 = _run_cli(["route", "save", "--json"])
            if rc2 == 0:
                _wait_core_ready()
            return rc2 != 0, txt2
        return False, txt

    if name == "shytokryto_profile_list":
        rc, txt = _run_cli(["profile", "list", "--json"])
        return rc != 0, txt

    if name == "shytokryto_profile_use":
        tgt = _validate_pos_str(args.get("target"), "target")
        rc, txt = _run_cli(["profile", "use", tgt, "--json"])
        if rc == 0:
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_profile_create":
        action = _validate_enum(args.get("action", "create"), ("create", "import"), "action")
        if action == "import":
            src = _validate_pos_str(args.get("source"), "source")
            rc, txt = _run_cli(["profile", "import", src, "--json"])
            if rc == 0:
                _wait_core_ready()
            return rc != 0, txt
        cmd = ["profile", "create"]
        pname = args.get("name")
        if isinstance(pname, str) and pname.strip():
            cmd.append(_validate_pos_str(pname, "name"))
        mode = _validate_enum(args.get("mode", "dual"), ("dual", "vps_only", "vpn_only"), "mode")
        cmd.extend(["--mode", mode])
        src = args.get("source")
        if isinstance(src, str) and src.strip():
            cmd.extend(["--from", _validate_pos_str(src, "source")])
        use_now = bool(args.get("use", False))
        if use_now:
            cmd.append("--use")
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        if rc == 0 and use_now:
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_sub_manage":
        action = _validate_enum(args.get("action", "list"), ("list", "enable", "disable", "refresh"), "action")
        if action in ("enable", "disable"):
            tgt = _validate_pos_str(args.get("target"), "target")
            rc, txt = _run_cli(["sub", action, tgt, "--json"])
            if rc == 0:
                _wait_core_ready()
            return rc != 0, txt
        rc, txt = _run_cli(["sub", action, "--json"])
        if rc == 0 and action == "refresh":
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_rule_list":
        rc, txt = _run_cli(["rule", "list", "--json"])
        return rc != 0, txt

    if name == "shytokryto_rule_manage":
        action = _validate_enum(args.get("action"), ("add", "edit", "enable", "disable", "remove"), "action")
        if action == "add":
            mt = _validate_enum(args.get("match_type"), _ALLOWED_RULE_TYPES, "match_type")
            val = _validate_pos_str(args.get("value"), "value")
            tgt = _validate_pos_str(args.get("target"), "target")
            cmd = ["rule", "add", mt, val, tgt]
            note = args.get("note")
            if isinstance(note, str) and note.strip():
                clean_note = note.replace("\r", " ").replace("\n", " ").replace("\x00", "").strip()
                cmd.append(f"--note={clean_note}")
            rc, txt = _run_cli(cmd)
            if rc == 0:
                _wait_core_ready()
            return rc != 0, txt
        idx = args.get("index")
        if isinstance(idx, bool) or not isinstance(idx, int) or idx < 1:
            raise ValueError("'index' must be a positive integer")
        if action == "edit":
            cmd = ["rule", "edit", str(idx)]
            changed = False
            if args.get("match_type") is not None:
                mt = _validate_enum(args.get("match_type"), _ALLOWED_RULE_TYPES, "match_type")
                cmd.append(f"--type={mt}")
                changed = True
            if args.get("value") is not None:
                cmd.append(f"--value={_validate_pos_str(args.get('value'), 'value')}")
                changed = True
            if args.get("target") is not None:
                cmd.append(f"--target={_validate_pos_str(args.get('target'), 'target')}")
                changed = True
            if isinstance(args.get("note"), str):
                clean_note = args["note"].replace("\r", " ").replace("\n", " ").replace("\x00", "").strip()
                cmd.append(f"--note={clean_note}")
                changed = True
            if not changed:
                raise ValueError("Specify at least one field to edit: match_type, value, target, or note")
            rc, txt = _run_cli(cmd)
            if rc == 0:
                _wait_core_ready()
            return rc != 0, txt
        rc, txt = _run_cli(["rule", action, str(idx)])
        if rc == 0:
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_game_list":
        rc, txt = _run_cli(["game", "list", "--json"])
        return rc != 0, txt

    if name == "shytokryto_game_manage":
        action = _validate_enum(args.get("action"), ("add", "edit", "enable", "disable", "remove"), "action")
        if action == "add":
            gname = _validate_pos_str(args.get("name"), "name")
            doms = _validate_domains_csv(args.get("domains"), "domains")
            rc, txt = _run_cli(["game", "add", gname, doms])
            if rc == 0:
                _wait_core_ready()
            return rc != 0, txt
        tgt = _validate_pos_str(args.get("target"), "target")
        if action == "edit":
            cmd = ["game", "edit", tgt]
            changed = False
            if args.get("name") is not None:
                cmd.append(f"--name={_validate_pos_str(args.get('name'), 'name')}")
                changed = True
            if args.get("domains") is not None:
                cmd.append(f"--domains={_validate_domains_csv(args.get('domains'), 'domains')}")
                changed = True
            if not changed:
                raise ValueError("Specify at least one field to edit: name or domains")
            rc, txt = _run_cli(cmd)
            if rc == 0:
                _wait_core_ready()
            return rc != 0, txt
        rc, txt = _run_cli(["game", action, tgt])
        if rc == 0:
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_rules_sync":
        action = _validate_enum(args.get("action", "status"), ("status", "sync"), "action")
        if action == "status":
            rc, txt = _run_cli(["rules", "status", "--json"])
            return rc != 0, txt
        cmd = ["rules", "sync", "--json"]
        if bool(args.get("force", False)):
            cmd.append("--force")
        if bool(args.get("offline", False)):
            cmd.append("--offline")
        rc, txt = _run_cli(cmd)
        return rc != 0, txt

    if name == "shytokryto_engine":
        tgt = args.get("target")
        cmd = ["engine"]
        if tgt is not None:
            cmd.append(_validate_enum(tgt, ("mihomo", "sing-box"), "target"))
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        if rc == 0 and tgt is not None:
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_profile_edit":
        action = _validate_enum(args.get("action"), ("rename", "subs_list", "subs_set"), "action")
        if action == "rename":
            tgt = _validate_pos_str(args.get("target"), "target")
            new_name = _validate_pos_str(args.get("name"), "name")
            rc, txt = _run_cli(["profile", "rename", tgt, new_name, "--json"])
            return rc != 0, txt
        prof_q = args.get("target")
        prof_flags = ["--profile", _validate_pos_str(prof_q, "target")] if isinstance(prof_q, str) and prof_q.strip() else []
        if action == "subs_list":
            rc, txt = _run_cli(["profile", "subs", "list", *prof_flags, "--json"])
            return rc != 0, txt
        subs_csv = _validate_pos_str(args.get("subs"), "subs")
        rc, txt = _run_cli(["profile", "subs", "set", subs_csv, *prof_flags, "--json"])
        if rc == 0:
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_browser":
        action = _validate_enum(args.get("action", "list"), ("list", "policy", "webrtc", "ext"), "action")
        if action == "list":
            rc, txt = _run_cli(["browser", "list", "--json"])
            return rc != 0, txt
        if action == "policy":
            tgt = _validate_pos_str(args.get("target", "all"), "target")
            enabled = args.get("enabled")
            if not isinstance(enabled, bool):
                raise ValueError("'enabled' must be a boolean for browser policy")
            rc, txt = _run_cli(["browser", "policy", tgt, "on" if enabled else "off", "--json"])
            return rc != 0, txt
        if action == "webrtc":
            enabled = args.get("enabled")
            if not isinstance(enabled, bool):
                raise ValueError("'enabled' must be a boolean for browser webrtc")
            rc, txt = _run_cli(["browser", "webrtc", "on" if enabled else "off", "--json"])
            return rc != 0, txt
        ext_k = _validate_enum(args.get("ext"), ("tz", "ub", "rtc", "all"), "ext")
        tgt = _validate_pos_str(args.get("target", "all"), "target")
        enabled = args.get("enabled")
        if not isinstance(enabled, bool):
            raise ValueError("'enabled' must be a boolean for browser ext (true=install, false=remove)")
        rc, txt = _run_cli(["browser", "ext", ext_k, tgt, "install" if enabled else "remove", "--json"])
        return rc != 0, txt

    if name == "shytokryto_killswitch":
        action = _validate_enum(args.get("action", "status"), ("status", "on"), "action")
        rc, txt = _run_cli(["ks", action])
        return rc != 0, txt

    if name == "shytokryto_captive":
        action = _validate_enum(args.get("action", "status"), ("status", "on", "off"), "action")
        rc, txt = _run_cli(["captive", action, "--json"])
        if rc == 0 and action == "off":
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_tunnel":
        action = _validate_enum(args.get("action"), ("on", "reconnect", "apply", "dns-flush"), "action")
        rc, txt = _run_cli([action])
        if rc == 0 and action in ("on", "reconnect", "apply"):
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_vps_status":
        action = _validate_enum(args.get("action", "status"), ("status", "check", "update", "sync", "clean-logs"), "action")
        rc, txt = _run_cli(["vps", action, "--json"], timeout=450 if action == "update" else 90)
        if rc == 0 and action == "update":
            time.sleep(2.0)
            _wait_core_ready(max_wait=12.0)
        return rc != 0, txt

    if name == "shytokryto_vps_sni_fallback":
        action = _validate_enum(args.get("action", "status"), ("status", "on", "off"), "action")
        cmd = ["vps", "sni-fallback", action]
        dom = args.get("domain")
        if isinstance(dom, str) and dom.strip():
            cmd.extend(["--domain", _validate_domain(dom, "domain")])
        port = args.get("port")
        if port is not None:
            if isinstance(port, bool) or not isinstance(port, int) or not (1 <= port <= 65535):
                raise ValueError("'port' must be an integer between 1 and 65535")
            cmd.extend(["--port", str(port)])
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        if rc == 0 and action in ("on", "off"):
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_settings_get":
        key = args.get("key")
        cmd = ["get"]
        if key is not None:
            cmd.append(_validate_pos_str(key, "key"))
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        return rc != 0, txt

    if name == "shytokryto_settings_set":
        key = _validate_enum(args.get("key"), _ALLOWED_SET_KEYS, "key")
        val = _validate_pos_str(args.get("value"), "value")
        rc, txt = _run_cli(["set", key, val, "--json"])
        if rc == 0 and key in ("engine", "transport", "mode", "secondary-country", "directions", "forbid-direct-ru", "forbid-direct-by", "forbid-direct-az", "lan-bypass", "auto-fallback"):
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_updates":
        rc, txt = _run_cli(["updates", "--json"])
        return rc != 0, txt

    if name == "shytokryto_update":
        tgt = _validate_enum(args.get("target"), ("rules_sync", "deps", "sing-box", "mihomo", "lulu"), "target")
        rc, txt = _run_cli(["update", tgt], timeout=300)
        if rc == 0 and tgt in ("deps", "sing-box", "mihomo"):
            _wait_core_ready()
        return rc != 0, txt

    if name == "shytokryto_docs":
        action = _validate_enum(args.get("action", "list"), ("list", "read", "search"), "action")
        lang = _validate_enum(args.get("lang", "ru"), ("ru", "en"), "lang")
        cmd = ["--lang", lang, "docs", action]
        if action == "read":
            pg = _validate_pos_str(args.get("page"), "page")
            if ".." in pg or "/" in pg or "\\" in pg:
                raise ValueError("'page' must be a guide filename or number")
            cmd.append(pg)
        elif action == "search":
            q = _validate_pos_str(args.get("query"), "query")
            cmd.append(q)
            lim = args.get("limit")
            if lim is not None:
                if isinstance(lim, bool) or not isinstance(lim, int) or not (1 <= lim <= 50):
                    raise ValueError("'limit' must be an integer between 1 and 50")
                cmd.extend(["--limit", str(lim)])
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        return rc != 0, txt

    if name == "shytokryto_app_ui":
        action = _validate_enum(args.get("action", "state"), ("state", "open"), "action")
        if action == "state":
            rc, txt = _run_cli(["ui", "state", "--json"])
            return rc != 0, txt
        cmd = ["ui", "open"]
        sec = args.get("section")
        if sec is not None:
            sec_v = _validate_enum(
                sec,
                ("routes", "rules", "setup", "profileParams", "subscriptions", "vps", "diagnostics", "browsers", "settings", "docs"),
                "section",
            )
            cmd.append(sec_v)
        rtab = args.get("rules_tab")
        if rtab is not None:
            rtab_v = _validate_enum(rtab, ("games", "otherRules", "countries", "direct", "reject", "system", "push"), "rules_tab")
            cmd.extend(["--rules-tab", rtab_v])
        dpage = args.get("doc_page")
        if dpage is not None:
            dp_v = _validate_pos_str(dpage, "doc_page")
            if ".." in dp_v or "/" in dp_v or "\\" in dp_v:
                raise ValueError("'doc_page' must be a guide filename or number")
            cmd.extend(["--doc", dp_v])
        prof = args.get("profile")
        if prof is not None:
            cmd.extend(["--profile", _validate_pos_str(prof, "profile")])
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        return rc != 0, txt

    if name == "shytokryto_discover":
        action = _validate_enum(args.get("action", "lookup"), ("connections", "lookup", "search"), "action")
        cmd = ["discover", action]
        q = args.get("query")
        if action in ("lookup", "search"):
            q_v = _validate_pos_str(q, "query")
            cmd.append(q_v)
        elif isinstance(q, str) and q.strip():
            cmd.extend(["--filter", _validate_pos_str(q, "query")])
        if action == "connections":
            w = args.get("watch_sec")
            if w is not None:
                if isinstance(w, bool) or not isinstance(w, int) or not (0 <= w <= 10):
                    raise ValueError("'watch_sec' must be an integer between 0 and 10")
                cmd.extend(["--watch", str(w)])
        lim = args.get("limit")
        if lim is not None:
            if isinstance(lim, bool) or not isinstance(lim, int) or not (1 <= lim <= 200):
                raise ValueError("'limit' must be an integer between 1 and 200")
            cmd.extend(["--limit", str(lim)])
        if bool(args.get("offline", False)):
            cmd.append("--offline")
        cmd.append("--json")
        rc, txt = _run_cli(cmd)
        return rc != 0, txt

    raise KeyError(f"Unknown tool: {name}")


def _looks_like_header_line(line: bytes, last_framing: str = "jsonl") -> bool:
    if b":" not in line or line.lstrip().startswith((b"{", b"[")):
        return False
    hdr_name = line.split(b":", 1)[0].strip().lower()
    if not hdr_name:
        return False
    if last_framing != "lsp" and hdr_name not in (b"content-length", b"content-type"):
        return False
    return all(
        (97 <= b <= 122) or (48 <= b <= 57) or b == 45
        for b in hdr_name
    )


def _read_message(last_framing: str = "jsonl") -> tuple[Any, str]:
    buf = sys.stdin.buffer
    while True:
        raw_line = buf.readline()
        if not raw_line:
            return None, last_framing
        stripped = raw_line.strip()
        if not stripped:
            continue
        if _looks_like_header_line(stripped, last_framing=last_framing):
            content_len: int | None = None
            hdr_err: str | None = None
            cur_line: bytes | None = stripped
            while cur_line is not None:
                if cur_line == b"":
                    break
                if hdr_err is None and cur_line.lower().startswith(b"content-length:"):
                    try:
                        parsed_len = int(cur_line.split(b":", 1)[1].strip())
                        if parsed_len <= 0:
                            hdr_err = "Content-Length must be positive"
                        elif parsed_len > _MAX_LSP_CONTENT_LENGTH:
                            hdr_err = f"Content-Length exceeds limit ({_MAX_LSP_CONTENT_LENGTH})"
                        else:
                            content_len = parsed_len
                    except ValueError:
                        hdr_err = "Invalid Content-Length header"
                nxt = buf.readline()
                if not nxt:
                    if hdr_err:
                        raise _FramedParseError(hdr_err, "lsp")
                    if content_len is None:
                        return None, "lsp"
                    raise _FramedParseError("Unexpected EOF in LSP headers", "lsp")
                cur_line = nxt.strip()
            if hdr_err:
                raise _FramedParseError(hdr_err, "lsp")
            if content_len is None:
                raise _FramedParseError("Missing Content-Length header", "lsp")
            chunks: list[bytes] = []
            remaining = content_len
            while remaining > 0:
                chunk = buf.read(remaining)
                if not chunk:
                    raise _FramedParseError("Truncated LSP message body", "lsp")
                chunks.append(chunk)
                remaining -= len(chunk)
            body = b"".join(chunks)
            try:
                return json.loads(body.decode("utf-8")), "lsp"
            except Exception as exc:
                raise _FramedParseError(f"Parse error: {exc}", "lsp") from exc
        try:
            return json.loads(stripped.decode("utf-8")), "jsonl"
        except Exception as exc:
            raise _FramedParseError(f"Parse error: {exc}", "jsonl") from exc


class _FramedParseError(ValueError):
    def __init__(self, message: str, framing: str) -> None:
        super().__init__(message)
        self.framing = framing


def _write_message(payload: Any, framing: str) -> bool:
    encoded = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    out = sys.stdout.buffer
    try:
        if framing == "lsp":
            header = f"Content-Length: {len(encoded)}\r\n\r\n".encode("ascii")
            out.write(header + encoded)
        else:
            out.write(encoded + b"\n")
        out.flush()
        return True
    except BrokenPipeError:
        return False


def _handle_request(req: Any) -> dict[str, Any] | None:
    if not isinstance(req, dict):
        return {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request"}}
    req_id = req.get("id")
    is_notification = "id" not in req
    if req.get("jsonrpc") != "2.0":
        if is_notification:
            return None
        return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32600, "message": "Invalid Request: jsonrpc must be '2.0'"}}
    method = req.get("method")
    raw_params = req.get("params")
    if "params" in req and raw_params is not None and not isinstance(raw_params, dict):
        if is_notification:
            return None
        return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32602, "message": "Invalid params: object expected"}}
    params = raw_params if isinstance(raw_params, dict) else {}

    if not isinstance(method, str) or not method:
        if is_notification:
            return None
        return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32600, "message": "Invalid Request"}}

    if is_notification or method == "notifications/initialized":
        return None

    if method == "initialize":
        client_proto = params.get("protocolVersion")
        proto = client_proto if isinstance(client_proto, str) and client_proto.strip() else "2024-11-05"
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": proto,
                "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": "shytokryto", "version": _read_version()},
            },
        }

    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}

    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": _TOOL_DEFS}}

    if method == "tools/call":
        t_name = params.get("name")
        t_args = params.get("arguments")
        if t_args is None:
            t_args = {}
        if not isinstance(t_name, str) or not isinstance(t_args, dict):
            return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32602, "message": "Invalid tool arguments"}}
        try:
            is_err, text = _execute_tool(t_name, t_args)
        except KeyError as exc:
            return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32602, "message": _redact(str(exc))}}
        except ValueError as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": _redact(str(exc))}], "isError": True},
            }
        except Exception as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {"content": [{"type": "text", "text": _redact(f"Execution error: {exc}")}], "isError": True},
            }
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {"content": [{"type": "text", "text": _redact(text)}], "isError": is_err},
        }

    return {"jsonrpc": "2.0", "id": req_id, "error": {"code": -32601, "message": f"Method not found: {method}"}}


def serve_stdio() -> int:
    last_framing = "jsonl"
    while True:
        try:
            msg, framing = _read_message(last_framing)
            last_framing = framing
        except _FramedParseError as exc:
            last_framing = exc.framing
            if not _write_message(
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": _redact(str(exc))}},
                last_framing,
            ):
                return 0
            continue
        except Exception as exc:
            if not _write_message(
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": _redact(f"Parse error: {exc}")}},
                last_framing,
            ):
                return 0
            continue
        if msg is None:
            return 0
        if isinstance(msg, list):
            if not msg:
                if not _write_message(
                    {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request: empty batch"}},
                    framing,
                ):
                    return 0
                continue
            replies = [r for item in msg for r in (_handle_request(item),) if r is not None]
            if replies and not _write_message(replies, framing):
                return 0
        elif isinstance(msg, dict):
            resp = _handle_request(msg)
            if resp is not None and not _write_message(resp, framing):
                return 0
        else:
            if not _write_message(
                {"jsonrpc": "2.0", "id": None, "error": {"code": -32600, "message": "Invalid Request"}},
                framing,
            ):
                return 0
    return 0


if __name__ == "__main__":
    raise SystemExit(serve_stdio())
