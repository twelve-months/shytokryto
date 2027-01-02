#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Unified CLI for shytokryto v0.1.4 (sing-box + mihomo, Schema v2; never prints secrets)."""
import argparse
import base64
import contextlib
import copy
import ctypes
import datetime
import fcntl
import getpass
import gzip
import hashlib
import io
import json
import os
import pathlib
import platform
import plistlib
import re
import secrets
import shlex
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

_HERE = pathlib.Path(__file__).resolve().parent
for _mod_dir in (str(_HERE), str(_HERE.parent / "vps")):
    if os.path.isdir(_mod_dir) and _mod_dir not in sys.path:
        sys.path.insert(0, _mod_dir)

from _common import (  # noqa: E402
    APP_DOMAIN,
    BACKUPS_DIR,
    BY_HEALTH_URL,
    CONFIG_DIR,
    CORE_CTL_DIR,
    CORE_DESIRED,
    CORE_STATUS,
    CORE_WAKEUP,
    EXT_TIMEZONE,
    EXT_UBLOCK_LITE,
    EXT_WEBRTC,
    HTTP_204_URL,
    INSTANCE_ID_FILE,
    NOTIFY_NAME,
    RU_HEALTH_URL,
    RUNTIME_SECRETS_JSON,
    SECRET_CONFIG_KEYS,
    STATE_JSON,
    SUPPORT_DIR,
    VAULT_KEY_PATH,
    _IS_SANDBOXED,
    _REAL_HOME,
    _SANDBOX_DIR,
    append_ssh_key_if_exists as _append_ssh_key_if_exists,
    atomic_write_json as _atomic_write_json,
    config_state_lock as _config_state_lock,
    configure_mcp_client as _configure_mcp_client,
    desired_lock as _desired_lock,
    detect_cli_lang as _common_detect_cli_lang,
    detect_installed_browsers as _detect_installed_browsers,
    detect_third_party_vpn as _detect_third_party_vpn,
    disconnect_all_mcp_clients as _disconnect_all_mcp_clients,
    effective_user_home as _effective_user_home,
    has_defined_ssh_host_alias as _has_defined_ssh_host_alias,
    inspect_cli_and_mcp as _inspect_cli_and_mcp,
    install_cli_launcher_and_path as _install_cli_launcher_and_path,
    list_docs_guides as _docs_list,
    normalize_portable_ssh_key_path as _normalize_portable_ssh_key_path,
    read_docs_guide as _docs_read,
    resolve_local_ssh_key_path as _resolve_local_ssh_key_path,
    resolve_repo_dir as _common_resolve_repo_dir,
    search_docs_guides as _docs_search,
    secrets_lock as _secrets_lock,
    ssh_env as _common_ssh_env,
    ssh_mux_opts as _ssh_mux_opts,
)
from vps_ops import VPS_PUSH_REMOTE_PY, VPS_TELEMETRY_PY  # noqa: E402

APPLY_PY = SUPPORT_DIR / "apply.py"
DIAG_PY = SUPPORT_DIR / "diag.py"
RULES_SYNC_PY = SUPPORT_DIR / "rules_sync.py"


def resolve_repo_dir():
    return _common_resolve_repo_dir(__file__)


REPO_DIR = resolve_repo_dir()


def _read_cli_version():
    candidates = [pathlib.Path(__file__).resolve().parent.parent / "VERSION"]
    if REPO_DIR:
        candidates.append(REPO_DIR / "VERSION")
    candidates.append(SUPPORT_DIR / "VERSION")
    for p in candidates:
        if p.exists():
            try:
                v = p.read_text(encoding="utf-8").strip().lstrip("vV")
                if v:
                    return v
            except Exception:
                pass
    return "0.1.4"


CLI_VERSION = _read_cli_version()

CATEGORIES = ["🌍 Мир", "🇷🇺 РФ", "🇧🇾 РБ", "🇦🇿 АЗ", "🎮 Игры", "🔔 Push", "🧲 Торренты", "⭐ Исключения"]
PRESET_GROUPS = [
    "VPN Авто", "VPN (БС) Авто", "VPN Авто (VPS)", "VPN Игры Авто", "VPN Торренты Авто",
    "VPN РФ Авто", "VPN РБ Авто", "VPN АЗ Авто",
    "VPN Ручной", "VPN Игры", "VPN Торренты", "VPN РФ", "VPN РБ", "VPN АЗ",
]
VPS_TARGETS = [
    "VPS",
    "VPS (Hysteria2)",
    "VPN Авто → VPS",
    "VPN (БС) Авто → VPS",
    "VPN Ручной → VPS",
    "DIRECT",
]

LEGACY_ROUTE_TAG_MAP = {
    "Proxy AZ": "VPS",
    "Proxy AZ (Hysteria2)": "VPS (Hysteria2)",
    "VPN Авто → Proxy AZ": "VPN Авто → VPS",
    "VPN Ручной → Proxy AZ": "VPN Ручной → VPS",
    "VPN Авто (AZ)": "VPN Авто (VPS)",
    "VPN Белые списки Авто": "VPN (БС) Авто",
    "VPN (БС) → VPS": "VPN (БС) Авто → VPS",
}

GROUP_ALIASES = {
    "world": "🌍 Мир", "мир": "🌍 Мир", "🌍 мир": "🌍 Мир",
    "ru": "🇷🇺 РФ", "рф": "🇷🇺 РФ", "🇷🇺 рф": "🇷🇺 РФ", "россия": "🇷🇺 РФ",
    "by": "🇧🇾 РБ", "рб": "🇧🇾 РБ", "🇧🇾 рб": "🇧🇾 РБ", "беларусь": "🇧🇾 РБ",
    "az": "🇦🇿 АЗ", "аз": "🇦🇿 АЗ", "🇦🇿 аз": "🇦🇿 АЗ", "азербайджан": "🇦🇿 АЗ", "vps-zone": "🇦🇿 АЗ",
    "games": "🎮 Игры", "игры": "🎮 Игры", "🎮 игры": "🎮 Игры",
    "push": "🔔 Push", "🔔 push": "🔔 Push",
    "torrents": "🧲 Торренты", "torrent": "🧲 Торренты", "p2p": "🧲 Торренты", "торренты": "🧲 Торренты", "🧲 торренты": "🧲 Торренты",
    "vpn-torrents": "VPN Торренты", "vpn торренты": "VPN Торренты",
    "exc": "⭐ Исключения", "exceptions": "⭐ Исключения", "исключения": "⭐ Исключения", "⭐ исключения": "⭐ Исключения", "other": "⭐ Исключения", "другие": "⭐ Исключения",
    "vpn-auto": "VPN Авто", "auto": "VPN Авто", "авто": "VPN Авто", "vpn авто": "VPN Авто",
    "auto-vps": "VPN Авто (VPS)", "vps-auto": "VPN Авто (VPS)", "vpn авто (vps)": "VPN Авто (VPS)",
    "auto-az": "VPN Авто (VPS)", "az-auto": "VPN Авто (VPS)", "авто-аз": "VPN Авто (VPS)", "vpn авто (az)": "VPN Авто (VPS)",
    "manual": "VPN Ручной", "ручной": "VPN Ручной", "vpn ручной": "VPN Ручной",
    "vpn-games": "VPN Игры", "игры-впн": "VPN Игры", "vpn игры": "VPN Игры",
    "vpn-ru": "VPN РФ", "впн-рф": "VPN РФ", "vpn рф": "VPN РФ",
    "vpn-by": "VPN РБ", "впн-рб": "VPN РБ", "vpn рб": "VPN РБ",
    "vpn-az": "VPN АЗ", "впн-аз": "VPN АЗ", "vpn аз": "VPN АЗ",
}

TARGET_ALIASES = {
    "chain": "VPN Авто → VPS", "chain-auto": "VPN Авто → VPS", "цепочка": "VPN Авто → VPS",
    "vpn авто → vps": "VPN Авто → VPS", "vpn авто → proxy az": "VPN Авто → VPS",
    "chain-manual": "VPN Ручной → VPS", "vpn ручной → vps": "VPN Ручной → VPS", "vpn ручной → proxy az": "VPN Ручной → VPS",
    "vps": "VPS", "proxy-az": "VPS", "proxy az": "VPS", "az": "VPS", "vision": "VPS", "xhttp": "VPS",
    "hy2": "VPS (Hysteria2)", "hysteria2": "VPS (Hysteria2)", "vps-hy2": "VPS (Hysteria2)",
    "vps (hysteria2)": "VPS (Hysteria2)", "proxy-az-hy2": "VPS (Hysteria2)", "proxy az (hysteria2)": "VPS (Hysteria2)",
    "vpn-auto": "VPN Авто", "auto": "VPN Авто", "авто": "VPN Авто",
    "vpn-wl": "VPN (БС) Авто", "wl-auto": "VPN (БС) Авто", "бс": "VPN (БС) Авто",
    "chain-wl": "VPN (БС) Авто → VPS", "wl-chain": "VPN (БС) Авто → VPS",
    "vpn-manual": "VPN Ручной", "manual": "VPN Ручной", "ручной": "VPN Ручной",
    "vpn-games": "VPN Игры", "games": "VPN Игры",
    "vpn-games-auto": "VPN Игры Авто", "games-auto": "VPN Игры Авто",
    "vpn-torrents": "VPN Торренты", "torrents": "VPN Торренты", "p2p": "VPN Торренты", "торренты": "VPN Торренты",
    "vpn-torrents-auto": "VPN Торренты Авто", "torrents-auto": "VPN Торренты Авто",
    "vpn-ru": "VPN РФ", "ru": "VPN РФ", "рф": "VPN РФ",
    "vpn-ru-auto": "VPN РФ Авто", "ru-auto": "VPN РФ Авто",
    "vpn-by": "VPN РБ", "by": "VPN РБ", "рб": "VPN РБ",
    "vpn-by-auto": "VPN РБ Авто", "by-auto": "VPN РБ Авто",
    "vpn-az": "VPN АЗ", "vpn-аз": "VPN АЗ", "аз": "VPN АЗ",
    "vpn-az-auto": "VPN АЗ Авто", "az-auto": "VPN АЗ Авто",
    "direct": "DIRECT", "reject": "REJECT", "block": "REJECT", "заблокировать": "REJECT",
}

BOOL_SETTINGS = {
    "auto-fallback": ("shytokryto.autoFallbackEnabled", True),
    "vpn-fallback-vps": ("shytokryto.vpnFallbackToVps", True),
    "az-ip-lock": ("shytokryto.proxyAzIpLock", True),
    "auto-refresh-sub": ("shytokryto.autoRefreshSubEnabled", True),
    "live-ping": ("shytokryto.autoPingEnabled.v2", False),
    "tab-ping": ("shytokryto.pingOnRoutesOpen", True),
    "open-on-launch": ("shytokryto.openWindowOnLaunch", False),
}

LEGACY_SETTING_ALIASES = {
    "chain-fallback-az": "vpn-fallback-vps",
    "vpn-fallback-az": "vpn-fallback-vps",
    "strict-vps-ip-lock": "az-ip-lock",
    "menubartintmode": "menubar-tint-mode",
    "always-show-qr-codes": "always-show-qr",
    "alwaysshowqrcodes": "always-show-qr",
    "auto-name-profiles": "auto-generate-profile-name",
    "autogenerateprofilename": "auto-generate-profile-name",
    "secondarycountrycode": "secondary-country",
    "secondary_country": "secondary-country",
    "secondary": "secondary-country",
    "notifications": "desktop-notifications",
}

SUPPORTED_SECONDARY_COUNTRIES = (
    "NONE", "RU", "BY",
)
SUPPORTED_DIRECTIONS = ("RU", "BY", "AZ")

DEFAULT_GAMES = [
    {"name": "Steam", "domains": ["steampowered.com", "steamcommunity.com", "steamstatic.com", "steamcontent.com", "steamserver.net", "steamgames.com", "steamusercontent.com", "steam-api.com", "steam-chat.com", "valvesoftware.com", "s.team"]},
    {"name": "Roblox", "domains": ["roblox.com", "rbxcdn.com", "rbxinfra.net"]},
    {"name": "MLBB", "domains": ["mobilelegends.com", "moonton.com", "youngjoygame.com", "mlbb.com", "mlbb.io", "mtgames.com", "mobilelegends.net"]},
    {"name": "Riot Games", "domains": ["riotgames.com", "riotcdn.net", "rgpub.io", "pvp.net", "playvalorant.com", "leagueoflegends.com", "lolesports.com", "lolstatic.com", "lolusercontent.com", "rstatic.net"]},
    {"name": "Epic Games", "domains": ["epicgames.com", "epicgames.dev", "epicgamescdn.com", "fortnite.com", "unrealengine.com", "easy.ac", "easyanticheat.net", "eac-cdn.com"]},
    {"name": "Battle.net", "domains": ["battle.net", "blizzard.com", "blz-contentstack.com"]},
    {"name": "EA", "domains": ["ea.com", "origin.com", "eastore.com", "eaplay.com", "easports.com", "electronicarts.com", "tnt-ea.com", "playapex.com", "apexlegends.com", "frostbite.com"]},
    {"name": "Supercell", "domains": ["supercell.com", "supercellid.com", "brawlstarsgame.com", "clashroyale.com", "clashofclans.com"]},
]

DEFAULT_ROUTES = {
    "world": "VPN Авто → VPS",
    "ru": "VPN РФ Авто",
    "by": "VPN РБ Авто",
    "az": "VPS",
    "games": "VPN Игры Авто",
    "push": "VPN Авто",
    "torrents": "VPN Торренты Авто",
    "exceptions": "VPN Авто",
}

CLI_LANG = "ru"


def detect_cli_lang(argv=None):
    return _common_detect_cli_lang(argv=argv)


def tr(ru, en):
    return en if CLI_LANG == "en" else ru


def err_tag():
    return tr("[ОШИБКА]", "[ERROR]")


def sub_env():
    env = os.environ.copy()
    env["SHYTOKRYTO_LANG"] = CLI_LANG
    return env


def _ssh_env():
    return _common_ssh_env(sub_env())


def normalize_route_tag(tag):
    s = str(tag or "").strip()
    return LEGACY_ROUTE_TAG_MAP.get(s, s)


_COSMOS_NAMES_RU = (
    "Вега", "Сириус", "Альтаир", "Полярис", "Орион", "Лира",
    "Зенит", "Комета", "Пульсар", "Ригель", "Капелла", "Антарес",
)
_COSMOS_NAMES_EN = (
    "Vega", "Sirius", "Altair", "Polaris", "Orion", "Lyra",
    "Zenith", "Comet", "Pulsar", "Rigel", "Capella", "Antares",
)


def _suggest_short_profile_name(profiles):
    used = {str(p.get("name") or "").strip().lower() for p in (profiles or []) if isinstance(p, dict)}
    pool = _COSMOS_NAMES_EN if CLI_LANG == "en" else _COSMOS_NAMES_RU
    for cand in pool:
        if cand.lower() not in used:
            return cand
    return f"{tr('Профиль', 'Profile')} {len(profiles or []) + 1}"


def post_app_notification(notif_name=NOTIFY_NAME):
    """Notify running shytokryto.app via CoreFoundation DistributedNotificationCenter."""
    if _IS_SANDBOXED:
        return
    try:
        cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
        cf.CFNotificationCenterGetDistributedCenter.restype = ctypes.c_void_p
        cf.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
        cf.CFStringCreateWithCString.restype = ctypes.c_void_p
        cf.CFNotificationCenterPostNotification.argtypes = [
            ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_bool
        ]
        cf.CFRelease.argtypes = [ctypes.c_void_p]
        center = cf.CFNotificationCenterGetDistributedCenter()
        name = cf.CFStringCreateWithCString(None, str(notif_name or NOTIFY_NAME).encode("utf-8"), 0x08000100)
        cf.CFNotificationCenterPostNotification(center, name, None, None, True)
        cf.CFRelease(name)
    except Exception:
        pass


def load_runtime_secrets():
    with _secrets_lock():
        if RUNTIME_SECRETS_JSON.exists():
            try:
                d = json.loads(RUNTIME_SECRETS_JSON.read_text(encoding="utf-8"))
                if isinstance(d, dict):
                    return d
            except Exception:
                pass
        return {}


def save_runtime_secrets(rt):
    if not isinstance(rt, dict):
        rt = {}
    with _secrets_lock():
        _atomic_write_json(RUNTIME_SECRETS_JSON, rt, indent=2, sort_keys=True, mode=0o600)


def _make_default_games():
    import uuid as uuid_mod
    return [
        {"id": str(uuid_mod.uuid4()).upper(), "name": g["name"], "domains": list(g["domains"]), "enabled": bool(g.get("enabled", True))}
        for g in DEFAULT_GAMES
    ]


def _make_default_profile(name="Основной", mode="dual", token=""):
    import uuid as uuid_mod
    tok = str(token or "").strip()
    if len(tok) < 16:
        tok = secrets.token_hex(32)
    return {
        "id": str(uuid_mod.uuid4()).upper(),
        "name": str(name or "Основной").strip() or "Основной",
        "remoteSubToken": tok,
        "routingMode": mode if mode in ("dual", "vps_only", "vpn_only") else "dual",
        "enabledSubscriptionIds": [],
        "enabledDirections": [],
        "forbidDirectByDirection": {"RU": True, "BY": True, "AZ": True},
        "autoFallback": True,
        "vpnFallbackToVps": True,
        "strictVpsIpLock": True,
        "lanBypass": True,
        "defaults": dict(DEFAULT_ROUTES),
        "games": _make_default_games(),
        "rules": [],
    }


def _friendly_sub_name(host):
    low = str(host or "").strip().lower()
    if "blanc" in low:
        return "BlancVPN"
    if "liberty" in low:
        return "LibertyVPN"
    if "amnezia" in low:
        return "AmneziaVPN"
    parts = [p for p in low.split(".") if p]
    if len(parts) >= 2:
        return parts[-2].capitalize()
    return str(host or "VPN")


def _extract_sub_token_from_url(url_str):
    m = re.search(r"/sub-([A-Za-z0-9_-]{16,128})/", str(url_str or ""))
    return m.group(1) if m else ""


def _normalize_profile_tags(prof):
    changed = False
    defs = prof.get("defaults")
    if isinstance(defs, dict):
        for dk, dv in list(defs.items()):
            if isinstance(dv, str):
                nv = normalize_route_tag(dv)
                if nv != dv:
                    defs[dk] = nv
                    changed = True
    rules = prof.get("rules")
    if isinstance(rules, list):
        for r in rules:
            if isinstance(r, dict) and isinstance(r.get("target"), str):
                nv = normalize_route_tag(r["target"])
                if nv != r["target"]:
                    r["target"] = nv
                    changed = True
    return changed


def _ensure_v2_state(state, rt=None):
    import uuid as uuid_mod
    changed = False
    if rt is None:
        rt = load_runtime_secrets()
    rt_dirty = False

    # Move any legacy root secrets into secrets_runtime.json
    for k in SECRET_CONFIG_KEYS:
        if k in state:
            val = str(state.pop(k) or "").strip()
            if val and not str(rt.get(k) or "").strip():
                rt[k] = val
                rt_dirty = True
            changed = True

    # Ensure subscriptions list and extract any inline URLs to secrets_runtime.json
    subs = state.get("subscriptions")
    if not isinstance(subs, list):
        subs = []
        state["subscriptions"] = subs
        changed = True
    sub_map = dict(rt.get("subUrlsById")) if isinstance(rt.get("subUrlsById"), dict) else {}
    for s in subs:
        if isinstance(s, dict) and "url" in s:
            u = str(s.pop("url") or "").strip()
            sid = str(s.get("id") or "").strip()
            if not sid:
                sid = str(uuid_mod.uuid4()).upper()
                s["id"] = sid
            if u and not str(sub_map.get(sid) or "").strip():
                sub_map[sid] = u
                if not str(rt.get("vpnSubUrl") or "").strip():
                    rt["vpnSubUrl"] = u
                rt_dirty = True
            changed = True

    leg_sub = str(rt.get("vpnSubUrl") or "").strip()
    if not subs and leg_sub:
        host = urllib.parse.urlsplit(leg_sub).hostname or "VPN"
        sid = str(uuid_mod.uuid4()).upper()
        subs.append({"id": sid, "name": _friendly_sub_name(host), "enabled": True})
        sub_map[sid] = leg_sub
        rt_dirty = True
        changed = True
    if sub_map != (rt.get("subUrlsById") or {}):
        rt["subUrlsById"] = sub_map
        rt_dirty = True

    # Convert v1 top-level profile fields into Schema v2 profiles array if missing
    tok_map = dict(rt.get("remoteSubTokensByProfileId")) if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
    profiles = state.get("profiles")
    if not isinstance(profiles, list) or not profiles:
        leg_mode = str(state.pop("routingMode", "") or "dual").strip()
        if leg_mode not in ("dual", "vps_only", "vpn_only"):
            leg_mode = "dual"
        leg_lan = bool(state.pop("lanBypass", True))
        leg_defs = state.pop("defaults", None)
        if not isinstance(leg_defs, dict):
            leg_defs = dict(DEFAULT_ROUTES)
        else:
            merged_defs = dict(DEFAULT_ROUTES)
            for dk, dv in leg_defs.items():
                merged_defs[dk] = normalize_route_tag(dv)
            leg_defs = merged_defs
        leg_games = state.pop("games", None)
        if not isinstance(leg_games, list) or not leg_games:
            leg_games = _make_default_games()
        leg_rules = state.pop("rules", None)
        if not isinstance(leg_rules, list):
            leg_rules = []
        leg_sec = state.pop("secondaryCountryCode", None)
        dirs = []
        if leg_sec is not None:
            sc = str(leg_sec).strip().upper()
            if sc in ("RU", "BY"):
                dirs.append(sc)
        elif str(state.get("serverIp") or "").strip() or subs:
            dirs.append("RU")
        vps_cc = str(state.get("vpsCountryCode") or "DE").strip().upper()
        if vps_cc == "AZ" and str(state.get("serverIp") or "").strip() and "AZ" not in dirs:
            dirs.append("AZ")
        tok = _extract_sub_token_from_url(rt.get("remoteSingBoxUrl") or "")
        prof = _make_default_profile(name="Основной", mode=leg_mode, token=tok)
        prof_tok = str(prof.pop("remoteSubToken", "") or "").strip() or secrets.token_hex(32)
        tok_map[prof["id"]] = prof_tok
        prof["lanBypass"] = leg_lan
        prof["defaults"] = leg_defs
        prof["games"] = leg_games
        prof["rules"] = leg_rules
        prof["enabledDirections"] = dirs
        _normalize_profile_tags(prof)
        profiles = [prof]
        state["profiles"] = profiles
        state["activeProfileId"] = prof["id"]
        state["selectedProfileId"] = prof["id"]
        changed = True
    else:
        for k in ("routingMode", "secondaryCountryCode", "lanBypass", "defaults", "games", "rules"):
            if k in state:
                state.pop(k, None)
                changed = True
        for p in profiles:
            if isinstance(p, dict):
                if not str(p.get("id") or "").strip():
                    p["id"] = str(uuid_mod.uuid4()).upper()
                    changed = True
                pid = str(p.get("id") or "").strip()
                had_inline_tok = "remoteSubToken" in p
                inline_tok = str(p.pop("remoteSubToken", "") or "").strip()
                if had_inline_tok:
                    changed = True
                rt_tok = str(tok_map.get(pid) or "").strip()
                eff_tok = rt_tok if len(rt_tok) >= 16 else (inline_tok if len(inline_tok) >= 16 else secrets.token_hex(32))
                if tok_map.get(pid) != eff_tok:
                    tok_map[pid] = eff_tok
                    rt_dirty = True
                if _normalize_profile_tags(p):
                    changed = True
    if tok_map != (rt.get("remoteSubTokensByProfileId") or {}):
        rt["remoteSubTokensByProfileId"] = tok_map
        rt_dirty = True

    valid_ids = {str(p.get("id") or "").strip(): p["id"] for p in profiles if isinstance(p, dict) and p.get("id")}
    act_id = str(state.get("activeProfileId") or "").strip()
    if act_id not in valid_ids and profiles:
        state["activeProfileId"] = profiles[0]["id"]
        changed = True
    sel_id = str(state.get("selectedProfileId") or "").strip()
    if sel_id not in valid_ids and profiles:
        state["selectedProfileId"] = state["activeProfileId"]
        changed = True

    if int(state.get("schemaVersion") or 1) < 2:
        state["schemaVersion"] = 2
        changed = True

    defaults_global = {
        "vpsCountryCode": str(state.get("vpsCountryCode") or "DE").strip().upper() or "DE",
        "coreEngine": state.get("coreEngine") if state.get("coreEngine") in ("sing-box", "mihomo") else "mihomo",
        "visionPort": str(state.get("visionPort") or state.get("serverPort") or "443"),
        "serverPort": str(state.get("serverPort") or state.get("visionPort") or "443"),
        "xhttpPort": str(state.get("xhttpPort") or "8443"),
        "panelPort": str(state.get("panelPort") or "33489"),
        "fingerprint": str(state.get("fingerprint") or "chrome"),
        "transport": str(state.get("transport") or "tcp"),
        "xhttpPath": str(state.get("xhttpPath") or "/api/v2/stream"),
        "rulesAutoSyncHours": int(state.get("rulesAutoSyncHours") if state.get("rulesAutoSyncHours") is not None else 6),
        "autoCheckAppUpdatesHours": int(state.get("autoCheckAppUpdatesHours") if state.get("autoCheckAppUpdatesHours") is not None else 12),
        "updateRepo": str(state.get("updateRepo") or "").strip() or (_detect_git_remote_repo() or "twelve-months/shytokryto"),
        "privateRepoUseGhCli": bool(state.get("privateRepoUseGhCli", True)),
        "requireBiometricAuth": bool(state.get("requireBiometricAuth", True)),
    }
    if state.get("updateRepo") in (None, "", "shytokryto/shytokryto", "twelve-months/shytokryto"):
        det_repo = _detect_git_remote_repo()
        if det_repo and state.get("updateRepo") != det_repo:
            state["updateRepo"] = det_repo
            changed = True
    for gk, gv in defaults_global.items():
        if state.get(gk) != gv and (gk not in state or state.get(gk) in (None, "")):
            state[gk] = gv
            changed = True

    if state.get("sshKeyPath"):
        norm_key = _normalize_portable_ssh_key_path(state.get("sshKeyPath"))
        if norm_key != state.get("sshKeyPath"):
            state["sshKeyPath"] = norm_key
            changed = True
    if rt_dirty:
        save_runtime_secrets(rt)
    return changed


def load_config_state():
    with _config_state_lock(exclusive=False):
        if STATE_JSON.exists():
            try:
                loaded = json.loads(STATE_JSON.read_text(encoding="utf-8"))
                if isinstance(loaded, dict):
                    return loaded
            except Exception:
                pass
    return {}


def get_active_profile(state):
    if not isinstance(state, dict):
        return {}
    profiles = state.get("profiles")
    if isinstance(profiles, list):
        if not profiles:
            prof = _make_default_profile()
            profiles.append(prof)
            state["activeProfileId"] = prof["id"]
            state["selectedProfileId"] = prof["id"]
            return prof
        act_id = str(state.get("activeProfileId") or "").strip().lower()
        if act_id:
            for p in profiles:
                if isinstance(p, dict) and str(p.get("id") or "").strip().lower() == act_id:
                    return p
        for p in profiles:
            if isinstance(p, dict):
                return p
    return state


def save_config_state(state):
    clean = copy.deepcopy(state) if isinstance(state, dict) else {}
    rt_updates = {}
    rt_sub_urls = {}
    rt_profile_tokens = {}

    for k in SECRET_CONFIG_KEYS:
        if k in clean:
            val = str(clean.pop(k) or "").strip()
            if val:
                rt_updates[k] = val

    subs = clean.get("subscriptions")
    if isinstance(subs, list):
        for s in subs:
            if isinstance(s, dict) and "url" in s:
                u = str(s.pop("url") or "").strip()
                sid = str(s.get("id") or "").strip()
                if u and sid:
                    rt_sub_urls[sid] = u

    profiles = clean.get("profiles")
    if isinstance(profiles, list):
        for p in profiles:
            if isinstance(p, dict) and "remoteSubToken" in p:
                tok = str(p.pop("remoteSubToken") or "").strip()
                pid = str(p.get("id") or "").strip()
                if tok and pid:
                    rt_profile_tokens[pid] = tok

    if rt_updates or rt_sub_urls or rt_profile_tokens:
        rt = load_runtime_secrets()
        for k, v in rt_updates.items():
            rt[k] = v
        if rt_sub_urls:
            cur_map = dict(rt.get("subUrlsById")) if isinstance(rt.get("subUrlsById"), dict) else {}
            cur_map.update(rt_sub_urls)
            rt["subUrlsById"] = cur_map
            if not str(rt.get("vpnSubUrl") or "").strip():
                rt["vpnSubUrl"] = next(iter(rt_sub_urls.values()))
        if rt_profile_tokens:
            cur_tok_map = (
                dict(rt.get("remoteSubTokensByProfileId"))
                if isinstance(rt.get("remoteSubTokensByProfileId"), dict)
                else {}
            )
            cur_tok_map.update(rt_profile_tokens)
            rt["remoteSubTokensByProfileId"] = cur_tok_map
        save_runtime_secrets(rt)

    with _config_state_lock(exclusive=True):
        _atomic_write_json(STATE_JSON, clean, indent=2, sort_keys=True, mode=0o600)


def resolve_apply_script():
    if APPLY_PY.exists():
        return APPLY_PY
    if REPO_DIR and (REPO_DIR / "cli/apply.py").exists():
        return REPO_DIR / "cli/apply.py"
    return APPLY_PY


def resolve_diag_script():
    if DIAG_PY.exists():
        return DIAG_PY
    if REPO_DIR and (REPO_DIR / "cli/diag.py").exists():
        return REPO_DIR / "cli/diag.py"
    return DIAG_PY


def resolve_rules_sync_script():
    if RULES_SYNC_PY.exists():
        return RULES_SYNC_PY
    if REPO_DIR and (REPO_DIR / "cli/rules_sync.py").exists():
        return REPO_DIR / "cli/rules_sync.py"
    return RULES_SYNC_PY


def resolve_subgen_script():
    if REPO_DIR and (REPO_DIR / "vps/shytokryto-subgen.py").exists():
        return REPO_DIR / "vps/shytokryto-subgen.py"
    for cand in (
        SUPPORT_DIR / "subgen.py",
        pathlib.Path("/Applications/shytokryto.app/Contents/Resources/subgen.py"),
        pathlib.Path.home() / "Applications/shytokryto.app/Contents/Resources/subgen.py",
    ):
        if cand.exists():
            return cand
    return SUPPORT_DIR / "subgen.py"


def resolve_sysctl_conf():
    if REPO_DIR and (REPO_DIR / "vps/99-shytokryto.conf").exists():
        return REPO_DIR / "vps/99-shytokryto.conf"
    for cand in (
        SUPPORT_DIR / "99-shytokryto.conf",
        pathlib.Path("/Applications/shytokryto.app/Contents/Resources/99-shytokryto.conf"),
        pathlib.Path.home() / "Applications/shytokryto.app/Contents/Resources/99-shytokryto.conf",
    ):
        if cand.exists():
            return cand
    return SUPPORT_DIR / "99-shytokryto.conf"


def resolve_app_binary():
    env_bin = (os.environ.get("SHYTOKRYTO_APP_BIN") or "").strip()
    if env_bin:
        return pathlib.Path(env_bin) if pathlib.Path(env_bin).is_file() else None
    for cand in (
        pathlib.Path("/Applications/shytokryto.app/Contents/MacOS/shytokryto"),
        pathlib.Path.home() / "Applications/shytokryto.app/Contents/MacOS/shytokryto",
    ):
        if cand.is_file():
            return cand
    return None


def _sync_vault_from_runtime(pull=False):
    if _IS_SANDBOXED and not _SANDBOX_DIR and not (os.environ.get("SHYTOKRYTO_APP_BIN") or "").strip():
        return False
    app_bin = resolve_app_binary()
    if app_bin is None:
        return False
    env = sub_env()
    if _IS_SANDBOXED and _SANDBOX_DIR:
        env["SHYTOKRYTO_SANDBOX_DIR"] = _SANDBOX_DIR
    cmd = [str(app_bin), "--cli-sync-vault"]
    if pull:
        cmd.append("--pull")
    try:
        r = subprocess.run(cmd, env=env, capture_output=True, timeout=10)
        return r.returncode == 0
    except Exception:
        return False


def mutate_desired(mutator):
    if not CORE_CTL_DIR.exists() or not os.access(CORE_CTL_DIR, os.W_OK):
        return False
    with _desired_lock(exclusive=True):
        cur = {}
        if CORE_DESIRED.exists():
            try:
                cur = json.loads(CORE_DESIRED.read_text(encoding="utf-8"))
            except Exception:
                cur = {}
        mutator(cur)
        _atomic_write_json(CORE_DESIRED, cur, indent=2, sort_keys=True, mode=0o600)
        if CORE_WAKEUP.exists():
            try:
                fd = os.open(str(CORE_WAKEUP), os.O_WRONLY | os.O_NONBLOCK)
                try:
                    os.write(fd, b"w\n")
                finally:
                    os.close(fd)
            except OSError:
                pass
    return True


def _flush_dns_via_daemon():
    if _IS_SANDBOXED:
        return False
    cored_sh = pathlib.Path("/usr/local/bin/shytokryto-cored.sh")
    try:
        if not cored_sh.exists() or "flushDnsNonce" not in cored_sh.read_text(encoding="utf-8", errors="ignore"):
            return False
        if not CORE_WAKEUP.exists():
            return False
        fd = os.open(str(CORE_WAKEUP), os.O_WRONLY | os.O_NONBLOCK)
        os.close(fd)
    except OSError:
        return False
    subprocess.run(["dscacheutil", "-flushcache"], capture_output=True, check=False)
    if mutate_desired(lambda d: d.update({"flushDnsNonce": int(d.get("flushDnsNonce") or 0) + 1})):
        time.sleep(0.15)
        return True
    return False


def read_daemon_status():
    if CORE_STATUS.exists():
        try:
            return json.loads(CORE_STATUS.read_text(encoding="utf-8"))
        except Exception:
            pass
    return {}


def _read_clash_api_secret():
    rt = load_runtime_secrets()
    sec = str(rt.get("clashApiSecret") or "").strip()
    if sec:
        return sec
    sb_p = SUPPORT_DIR / "sing-box.json"
    if sb_p.exists():
        try:
            d = json.loads(sb_p.read_text(encoding="utf-8"))
            if isinstance(d, dict):
                sec = str(((d.get("experimental") or {}).get("clash_api") or {}).get("secret") or "").strip()
                if sec:
                    return sec
        except Exception:
            pass
    st = load_config_state()
    return str(st.get("clashApiSecret") or "").strip()


def _clash_api_base():
    if _IS_SANDBOXED:
        ov = str(os.environ.get("SHYTOKRYTO_CLASH_API_URL") or "").strip().rstrip("/")
        if ov.startswith("http://127.0.0.1:") or ov.startswith("http://localhost:"):
            return ov
        return ""
    return "http://127.0.0.1:9090"


def api_req(method, path, body=None, timeout=4.0):
    base = _clash_api_base()
    if not base:
        raise urllib.error.URLError("Clash API disabled in sandbox mode")
    url = f"{base}{path}"
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    secret = _read_clash_api_secret()
    if secret:
        req.add_header("Authorization", f"Bearer {secret}")
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        raw = resp.read()
        if not raw:
            return resp.status, {}
        try:
            return resp.status, json.loads(raw.decode("utf-8"))
        except Exception:
            return resp.status, {}


def is_excluded(name):
    low = name.lower()
    return ("ukraine" in low) or ("украин" in low) or ("киев" in low) or ("kyiv" in low) or ("kiev" in low) or ("🇺🇦" in name)


def read_default_bool(key, fallback):
    if _IS_SANDBOXED:
        return fallback
    if not shutil.which("defaults"):
        return fallback
    res = subprocess.run(["defaults", "read", APP_DOMAIN, key], text=True, capture_output=True)
    if res.returncode != 0:
        return fallback
    val = res.stdout.strip().lower()
    return val in ("1", "true", "yes")


def read_default_int(key, fallback):
    if _IS_SANDBOXED:
        return fallback
    if not shutil.which("defaults"):
        return fallback
    res = subprocess.run(["defaults", "read", APP_DOMAIN, key], text=True, capture_output=True)
    if res.returncode != 0:
        return fallback
    try:
        return int(res.stdout.strip())
    except Exception:
        return fallback


def read_default_str(key, fallback):
    if _IS_SANDBOXED:
        return fallback
    if not shutil.which("defaults"):
        return fallback
    res = subprocess.run(["defaults", "read", APP_DOMAIN, key], text=True, capture_output=True)
    if res.returncode != 0:
        return fallback
    v = res.stdout.strip().lower()
    if key == "shytokryto.lang":
        return v if v in ("ru", "en") else fallback
    return res.stdout.strip() or fallback


def _has_vpn_configured(st, rt=None):
    if rt is None:
        rt = load_runtime_secrets()
    sub_map = rt.get("subUrlsById") if isinstance(rt.get("subUrlsById"), dict) else {}
    subs = st.get("subscriptions")
    if isinstance(subs, list) and subs:
        for s in subs:
            if not isinstance(s, dict) or s.get("enabled", True) is False:
                continue
            sid = str(s.get("id") or "").strip()
            u = str(sub_map.get(sid) or s.get("url") or "").strip()
            if not u and len(subs) == 1:
                u = str(rt.get("vpnSubUrl") or st.get("vpnSubUrl") or "").strip()
            if u.startswith(("http://", "https://")):
                return True
        return False
    leg = str(rt.get("vpnSubUrl") or st.get("vpnSubUrl") or "").strip()
    return leg.startswith(("http://", "https://"))


def resolve_enabled_directions(st):
    prof = get_active_profile(st)
    raw_dirs = prof.get("enabledDirections")
    if isinstance(raw_dirs, list):
        out = []
        for item in raw_dirs:
            code = str(item or "").strip().upper()
            if code in SUPPORTED_DIRECTIONS and code not in out:
                out.append(code)
        return out
    dirs = []
    sec = resolve_secondary_country(st)
    if sec in ("RU", "BY"):
        dirs.append(sec)
    if str(st.get("vpsCountryCode") or "").strip().upper() == "AZ" and "AZ" not in dirs:
        dirs.append("AZ")
    return dirs


def resolve_secondary_country(st):
    prof = get_active_profile(st)
    raw_dirs = prof.get("enabledDirections")
    if isinstance(raw_dirs, list):
        norm = [str(x or "").strip().upper() for x in raw_dirs]
        if "RU" in norm:
            return "RU"
        if "BY" in norm:
            return "BY"
        return "NONE"
    raw = prof.get("secondaryCountryCode") if "secondaryCountryCode" in prof else st.get("secondaryCountryCode")
    if raw is not None:
        val = str(raw).strip().upper()
        return val if val in ("RU", "BY") else "NONE"
    had_setup = bool(str(st.get("serverIp") or "").strip() or _has_vpn_configured(st))
    return "RU" if had_setup else "NONE"


def collect_settings():
    st = load_config_state()
    prof = get_active_profile(st)
    out = {
        "engine": str(st.get("coreEngine") or "mihomo"),
        "transport": str(st.get("transport") or "tcp").strip().lower(),
        "mode": str(prof.get("routingMode") or st.get("routingMode") or "dual"),
        "directions": resolve_enabled_directions(st),
        "secondary-country": resolve_secondary_country(st),
        "lan-bypass": bool(prof.get("lanBypass", st.get("lanBypass", True))),
    }
    for k, (dk, dflt) in BOOL_SETTINGS.items():
        out[k] = read_default_bool(dk, dflt)
    if "autoFallback" in prof:
        out["auto-fallback"] = bool(prof["autoFallback"])
    if "vpnFallbackToVps" in prof:
        out["vpn-fallback-vps"] = bool(prof["vpnFallbackToVps"])
    if "strictVpsIpLock" in prof:
        out["az-ip-lock"] = bool(prof["strictVpsIpLock"])
    if "openWindowOnLaunch" in st:
        out["open-on-launch"] = bool(st.get("openWindowOnLaunch", False))
    out["auto-generate-profile-name"] = bool(st.get("autoGenerateProfileName", True))
    out["always-show-qr"] = bool(st.get("alwaysShowQrCodes", False))
    raw_tint = str(st.get("menubarTintMode") or "").strip() or read_default_str("shytokryto.menubarTintMode", "alwaysColored")
    tint_rev = {
        "alwaysColored": "always-colored",
        "monochromeAlerts": "monochrome",
        "alwaysColoredFull": "always-colored-full",
        "monochromeAlertsFull": "monochrome-full",
    }
    out["menubar-tint-mode"] = tint_rev.get(raw_tint, "always-colored")
    raw_app = str(st.get("appearanceMode") or "").strip().lower() or read_default_str("shytokryto.appearance", "system").strip().lower()
    out["appearance"] = raw_app if raw_app in ("system", "light", "dark") else "system"
    raw_pres = str(st.get("presenceMode") or "").strip() or read_default_str("shytokryto.presenceMode", "menuBarOnly").strip()
    pres_rev = {"menuBarOnly": "menubar", "dockOnly": "dock", "both": "both"}
    out["presence"] = pres_rev.get(raw_pres, "menubar")
    try:
        rsh = int(st.get("rulesAutoSyncHours") if st.get("rulesAutoSyncHours") is not None else 6)
    except Exception:
        rsh = 6
    out["rules-sync-hours"] = rsh if rsh in (0, 6, 12, 24, 168) else 6
    forbid_map = prof.get("forbidDirectByDirection") if isinstance(prof.get("forbidDirectByDirection"), dict) else {}
    out["forbid-direct-ru"] = bool(forbid_map.get("RU", True))
    out["forbid-direct-by"] = bool(forbid_map.get("BY", True))
    out["forbid-direct-az"] = bool(forbid_map.get("AZ", True))
    dn_lvl = read_default_str("shytokryto.desktopNotificationLevel", "").strip().lower()
    if dn_lvl not in ("off", "important", "all"):
        dn_lvl = "important" if read_default_bool("shytokryto.desktopNotifications", False) else "off"
    out["desktop-notifications"] = dn_lvl
    in_lvl = read_default_str("shytokryto.inAppToastLevel", "all").strip().lower()
    out["in-app-notifications"] = in_lvl if in_lvl in ("all", "important", "off") else "all"
    out["live-ping-interval"] = read_default_int("shytokryto.autoPingInterval", 60)
    out["lang"] = read_default_str("shytokryto.lang", "ru")
    return out


def detect_tun():
    if _IS_SANDBOXED:
        return ""
    res = subprocess.run(["/sbin/ifconfig"], text=True, capture_output=True)
    cur = ""
    for line in (res.stdout or "").splitlines():
        if line and not line[0].isspace() and ":" in line:
            cand = line.split(":", 1)[0]
            cur = cand if re.match(r"^utun\d+$", cand) else ""
        if cur and ("172.19.0." in line or "198.18.0." in line):
            return cur
    return ""


def detect_captive_remaining():
    if _IS_SANDBOXED:
        return 0
    p = pathlib.Path("/var/run/shytokryto-captive-until")
    if not p.exists():
        return 0
    try:
        until = int(p.read_text(encoding="utf-8").strip())
        return max(0, until - int(time.time()))
    except Exception:
        return 0


def detect_killswitch():
    if _IS_SANDBOXED:
        return {"installed": False, "core_daemon_installed": False, "state": "not_installed", "captive_remaining_sec": 0, "daemon_alive": False}
    installed = pathlib.Path("/Library/LaunchDaemons/local.shytokryto.killswitch.plist").exists()
    core_installed = pathlib.Path("/Library/LaunchDaemons/local.shytokryto.core.plist").exists()
    if not installed:
        return {"installed": False, "core_daemon_installed": core_installed, "state": "not_installed"}
    cap_rem = detect_captive_remaining()
    if cap_rem > 0:
        st = "captive_portal"
    elif pathlib.Path("/var/run/shytokryto-killswitch.frozen").exists():
        st = "frozen"
    elif pathlib.Path("/var/db/shytokryto-killswitch.disabled").exists():
        st = "disabled"
    elif pathlib.Path("/var/run/shytokryto-killswitch.armed").exists():
        st = "armed"
    else:
        st = "standby"
    daemon_alive = subprocess.run(["pgrep", "-f", "shytokryto-killswitch.sh"], capture_output=True).returncode == 0
    return {
        "installed": True,
        "core_daemon_installed": core_installed,
        "state": st,
        "captive_remaining_sec": cap_rem,
        "daemon_alive": daemon_alive,
    }


def detect_lulu():
    if _IS_SANDBOXED:
        return {"installed": False, "ext_active": False, "paused": False, "ui_running": False}
    installed = pathlib.Path("/Applications/LuLu.app").exists() or (_REAL_HOME / "Applications/LuLu.app").exists()
    ui_running = subprocess.run(["pgrep", "-ix", "LuLu"], capture_output=True).returncode == 0
    ext = subprocess.run(["systemextensionsctl", "list"], text=True, capture_output=True)
    ext_out = (ext.stdout or "").lower()
    ext_active = "com.objective-see.lulu.extension" in ext_out and ("activated" in ext_out or "enabled" in ext_out)
    paused = False
    for lp in (pathlib.Path("/Library/Objective-See/LuLu/preferences.plist"), _REAL_HOME / "Library/Preferences/com.objective-see.lulu.plist"):
        if lp.exists():
            try:
                if bool(plistlib.loads(lp.read_bytes()).get("disabled")):
                    paused = True
                    break
            except Exception:
                pass
    return {"installed": installed, "ext_active": ext_active, "paused": paused, "ui_running": ui_running}


def fetch_external_ip():
    for url in ("https://api4.ipify.org", "https://ipv4.icanhazip.com", "https://api.ipify.org"):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": f"shytokryto/{CLI_VERSION}"})
            with urllib.request.urlopen(req, timeout=3.5) as resp:
                ip = resp.read().decode("utf-8", errors="ignore").strip()
                if re.match(r"^\d{1,3}(\.\d{1,3}){3}$", ip):
                    return ip
        except Exception:
            pass
    return ""


def _discover_mihomo_vpn_providers():
    prov_keys = []
    try:
        _, p_root = api_req("GET", "/providers/proxies", timeout=3.0)
        if isinstance(p_root, dict):
            providers = p_root.get("providers")
            if isinstance(providers, dict):
                for pk, pobj in providers.items():
                    if isinstance(pobj, dict):
                        vt = str(pobj.get("vehicleType") or pobj.get("type") or "").upper()
                        if vt == "HTTP":
                            prov_keys.append(str(pk))
    except Exception:
        pass
    return prov_keys


def _refresh_mihomo_providers(timeout=9.0):
    refreshed = False
    for pname in _discover_mihomo_vpn_providers():
        try:
            api_req("PUT", f"/providers/proxies/{urllib.parse.quote(str(pname), safe='')}", timeout=timeout)
            refreshed = True
        except Exception:
            pass
    return refreshed


def get_proxies_map():
    _, data = api_req("GET", "/proxies", timeout=2.5)
    return data.get("proxies") or {}


def resolve_leaf(proxies, name):
    curr = name
    seen = {name}
    while curr in proxies:
        nxt = proxies[curr].get("now")
        if not nxt or nxt in seen:
            break
        seen.add(nxt)
        curr = nxt
    return curr


def last_delay(proxies, name):
    direct_measured = {
        "DIRECT", "VPS", "VPS · Основной", "VPS (Fallback SNI)", "VPS (Hysteria2)",
        "VPN Авто → VPS", "VPN Авто → VPS · Основной", "VPN Авто → VPS (Fallback SNI)",
        "VPN Ручной → VPS", "VPN Ручной → VPS · Основной", "VPN Ручной → VPS (Fallback SNI)",
    }

    def _entry_latest(obj):
        hist = (obj or {}).get("history") or []
        if hist and isinstance(hist[-1], dict):
            d = hist[-1].get("delay")
            ts = str(hist[-1].get("time") or "")
            if isinstance(d, int) and d > 0:
                return d, ts
        return None, ""

    d_self, ts_self = _entry_latest(proxies.get(name))
    if name in direct_measured:
        return d_self
    leaf = resolve_leaf(proxies, name)
    if leaf != name:
        d_leaf, ts_leaf = _entry_latest(proxies.get(leaf))
        if d_leaf is not None and d_self is not None:
            if ts_leaf and ts_self:
                try:
                    dt_leaf = datetime.datetime.fromisoformat(ts_leaf.replace("Z", "+00:00"))
                    dt_self = datetime.datetime.fromisoformat(ts_self.replace("Z", "+00:00"))
                    return d_leaf if dt_leaf >= dt_self else d_self
                except Exception:
                    return d_leaf
            return d_leaf
        if d_leaf is not None:
            return d_leaf
    return d_self


def probe_delay(target, url=HTTP_204_URL, timeout_ms=4000):
    enc_t = urllib.parse.quote(target, safe="")
    enc_u = urllib.parse.quote(url, safe="")
    try:
        _, data = api_req("GET", f"/proxies/{enc_t}/delay?timeout={timeout_ms}&url={enc_u}", timeout=timeout_ms / 1000.0 + 1.5)
        d = data.get("delay")
        return int(d) if isinstance(d, int) and d > 0 else -1
    except Exception:
        return -1


def parse_bool(raw):
    low = str(raw).strip().lower()
    if low in ("1", "true", "on", "yes", "enable", "enabled", "вкл", "да"):
        return True
    if low in ("0", "false", "off", "no", "disable", "disabled", "выкл", "нет"):
        return False
    raise ValueError(tr(f"Ожидалось on/off, получено: {raw}", f"Expected on/off, got: {raw}"))


def localize_ks_state(st, cap_sec=0):
    if st == "captive_portal":
        return tr(f"гостевой Wi‑Fi ({cap_sec} с)", f"captive Wi‑Fi ({cap_sec}s)")
    mapping = {
        "not_installed": tr("не установлен", "not installed"),
        "frozen": tr("заморожен", "frozen"),
        "disabled": tr("на паузе", "paused"),
        "armed": tr("на охране", "armed"),
        "standby": tr("ожидание", "standby"),
    }
    return mapping.get(st, st)


def _fmt_ts(ts):
    try:
        v = int(float(ts or 0))
    except Exception:
        return ""
    if v <= 0:
        return ""
    return datetime.datetime.fromtimestamp(v).strftime("%d.%m.%Y, %H:%M")


def _read_subscription_timestamps():
    last_live = 0
    last_chk = 0
    used_cache = False
    cnt = 0
    skipped_nodes = 0
    skipped_reasons = {}
    engine_skipped = {}
    ps_p = SUPPORT_DIR / "provider_status.json"
    if ps_p.exists():
        try:
            ps = json.loads(ps_p.read_text(encoding="utf-8"))
            last_live = max(last_live, int(ps.get("lastLiveSuccessAt") or 0))
            last_chk = max(last_chk, int(ps.get("updatedAt") or 0))
            used_cache = bool(ps.get("usedCacheFallback"))
            cnt = int(ps.get("nodeCount") or 0)
            skipped_nodes = int(ps.get("skippedNodes") or 0)
            if isinstance(ps.get("skippedReasons"), dict):
                skipped_reasons = {str(k): int(v) for k, v in ps["skippedReasons"].items() if int(v or 0) > 0}
            if isinstance(ps.get("engineSkipped"), dict):
                engine_skipped = ps["engineSkipped"]
        except Exception:
            pass
    for p in (SUPPORT_DIR / "provider_cache.json", SUPPORT_DIR / "providers/vpn.yaml", SUPPORT_DIR / "providers/vpn_0.yaml"):
        if p.exists():
            try:
                mt = int(p.stat().st_mtime)
                last_live = max(last_live, mt)
                last_chk = max(last_chk, mt)
                if p.name == "provider_cache.json" and cnt == 0:
                    arr = json.loads(p.read_text(encoding="utf-8"))
                    if isinstance(arr, list):
                        cnt = len(arr)
            except Exception:
                pass
    return {
        "cached_nodes": cnt,
        "skipped_nodes": skipped_nodes,
        "skipped_reasons": skipped_reasons,
        "engine_skipped": engine_skipped,
        "last_updated_at": last_live,
        "last_updated_formatted": _fmt_ts(last_live),
        "last_checked_at": last_chk,
        "using_cache_fallback": used_cache,
    }


def _read_dep_updates_checked_at():
    p = SUPPORT_DIR / "dep_updates_status.json"
    if p.exists():
        try:
            d = json.loads(p.read_text(encoding="utf-8"))
            return int(float(d.get("checkedAt") or 0))
        except Exception:
            pass
    return 0


def _write_dep_updates_status(items, locks):
    now_ts = int(time.time())
    payload = {"checkedAt": now_ts, "dependencies": items, "locks": locks}
    try:
        out_p = SUPPORT_DIR / "dep_updates_status.json"
        _atomic_write_json(out_p, payload, indent=2, sort_keys=False, mode=0o600)
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(
                ["defaults", "write", APP_DOMAIN, "shytokryto.lastDepUpdateCheckAt", "-float", str(float(now_ts))],
                capture_output=True,
            )
    except Exception:
        pass
    return now_ts


def cmd_status(args):
    cfg = load_config_state()
    prof = get_active_profile(cfg)
    dstat = read_daemon_status()
    engine = str(dstat.get("engine") or cfg.get("coreEngine") or "mihomo")
    mode = str(prof.get("routingMode") or cfg.get("routingMode") or "dual")
    vps_cc = str(cfg.get("vpsCountryCode") or "DE").upper()
    dirs = resolve_enabled_directions(cfg)
    core_running = bool(dstat.get("running")) or (
        (not _IS_SANDBOXED)
        and subprocess.run(["pgrep", "-x", "sing-box" if engine == "sing-box" else "mihomo"], capture_output=True).returncode == 0
    )
    tun = detect_tun()
    ks = detect_killswitch()
    lulu = detect_lulu()
    third_party = _detect_third_party_vpn()
    settings = collect_settings()
    ip = fetch_external_ip() if ((not _IS_SANDBOXED) and (not args.no_ip) and ks.get("state") != "frozen") else ""

    api_ok = False
    cats = {}
    presets = {}
    vps = {}
    issues = []

    try:
        proxies = get_proxies_map()
        api_ok = bool(proxies)
        for c in CATEGORIES:
            if c in proxies:
                now = proxies[c].get("now", "")
                cats[c] = {"target": now, "leaf": resolve_leaf(proxies, now), "delay_ms": last_delay(proxies, now)}
        for g in PRESET_GROUPS:
            if g in proxies:
                now = proxies[g].get("now", "")
                presets[g] = {"target": now, "leaf": resolve_leaf(proxies, now), "delay_ms": last_delay(proxies, g)}
        for t in VPS_TARGETS:
            if t in proxies:
                vps[t] = {"delay_ms": last_delay(proxies, t)}
    except Exception:
        pass

    if not tun:
        issues.append("vpn_disconnected")
    if not ks.get("core_daemon_installed"):
        issues.append("core_daemon_not_installed")
    if ks.get("state") == "frozen":
        issues.append("killswitch_frozen")
    elif ks.get("installed") and ks.get("state") == "disabled":
        issues.append("killswitch_disabled")
    if lulu.get("installed") and (not lulu.get("ext_active") or lulu.get("paused")):
        issues.append("lulu_inactive_or_paused")

    sub_meta = _read_subscription_timestamps()
    dep_chk_at = _read_dep_updates_checked_at()

    payload = {
        "vpn": {
            "engine": engine,
            "mode": mode,
            "profile": str(prof.get("name") or ""),
            "profile_id": str(prof.get("id") or ""),
            "directions": dirs,
            "vps_country": vps_cc,
            "core_running": core_running,
            "connected": bool(tun),
            "tun": tun,
            "api_ok": api_ok,
            "external_ip": ip,
        },
        "subscription": sub_meta,
        "last_dep_check_at": dep_chk_at,
        "killswitch": ks,
        "lulu": lulu,
        "thirdPartyVpn": third_party,
        "categories": cats,
        "presets": presets,
        "vps": vps,
        "settings": settings,
        "issues": issues,
    }

    if args.json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 0

    daemon_note = tr(" (демон активен)", " (daemon alive)") if ks.get("daemon_alive") else ""
    if not lulu["installed"]:
        lulu_st = tr("не установлен", "not installed")
    elif not lulu["ext_active"]:
        lulu_st = tr("расширение выключено", "extension inactive")
    elif lulu["paused"]:
        lulu_st = tr("на паузе", "paused")
    else:
        lulu_st = tr("активен", "active")

    prof_note = f" | Profile: {prof.get('name')}" if prof.get("name") else ""
    print(f"VPN ({engine}): {'ON (' + tun + ')' if tun else 'OFF'} | Mode: {mode}{prof_note} | IPv4: {ip or '—'}")
    print(f"Kill Switch:    {localize_ks_state(ks['state'], ks.get('captive_remaining_sec', 0))}{daemon_note}")
    print(f"LuLu Firewall:  {lulu_st} | UI: {'ON' if lulu['ui_running'] else 'OFF'}")
    if third_party.get("detected"):
        tp_list = ", ".join(str(x) for x in (third_party.get("items") or []))
        print(f"{tr('Сторонний VPN:', 'Third-Party VPN:')} {tp_list}")
    if mode != "vps_only" and (sub_meta["cached_nodes"] > 0 or sub_meta["skipped_nodes"] > 0):
        ts_txt = f" ({sub_meta['last_updated_formatted']})" if sub_meta["last_updated_formatted"] else ""
        skip_txt = f" ({tr('пропущено', 'skipped')}: {sub_meta['skipped_nodes']})" if sub_meta["skipped_nodes"] > 0 else ""
        print(f"Subscription:   {sub_meta['cached_nodes']} nodes{ts_txt}{skip_txt}")
    if cats:
        print(f"\n{tr('Категории:', 'Categories:')}")
        for c, info in cats.items():
            ms = f" ({info['delay_ms']} ms)" if info["delay_ms"] else ""
            leaf = f" -> {info['leaf']}" if info["leaf"] and info["leaf"] != info["target"] else ""
            print(f"  {c:14} {info['target']}{leaf}{ms}")
    if presets:
        print(f"\n{tr('Пресеты VPN:', 'VPN Presets:')}")
        for g, info in presets.items():
            ms = f" ({info['delay_ms']} ms)" if info["delay_ms"] else ""
            print(f"  {g:14} {info['target']}{ms}")
    print(f"\n{tr('Настройки:', 'Settings:')}")
    for k, v in settings.items():
        if isinstance(v, bool):
            val = "on" if v else "off"
        else:
            val = str(v)
        print(f"  {k:20} {val}")
    if issues:
        print(f"\n{tr('Внимание:', 'Attention:')}", ", ".join(issues))
    return 0


def cmd_route_list(args):
    try:
        proxies = get_proxies_map()
    except Exception as e:
        print(f"{err_tag()} {tr('API ядра (9090) недоступен:', 'Core API (9090) unreachable:')} {e}", file=sys.stderr)
        return 1
    out = {}
    for g in CATEGORIES + PRESET_GROUPS:
        if g in proxies:
            raw_all = proxies[g].get("all") or []
            clean_all = [x for x in raw_all if not is_excluded(x)]
            out[g] = {"now": proxies[g].get("now", ""), "leaf": resolve_leaf(proxies, g), "options": clean_all}
    if args.json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
        return 0
    for g, info in out.items():
        opts = info["options"]
        preview = ", ".join(opts[:8]) + (f" ... (+{len(opts) - 8})" if len(opts) > 8 else "")
        print(f"{g}: {info['now']}  |  [{preview}]")
    return 0


def cmd_route_set(args):
    try:
        proxies = get_proxies_map()
    except Exception as e:
        print(f"{err_tag()} {tr('API ядра (9090) недоступен:', 'Core API (9090) unreachable:')} {e}", file=sys.stderr)
        return 1

    raw_g = args.group.strip()
    group = GROUP_ALIASES.get(raw_g.lower(), raw_g)
    if group not in proxies:
        for k in proxies:
            if raw_g.lower() in k.lower():
                group = k
                break
    if group not in proxies:
        print(f"{err_tag()} {tr('Группа не найдена:', 'Group not found:')} {args.group}", file=sys.stderr)
        return 1

    opts = [x for x in (proxies[group].get("all") or []) if not is_excluded(x)]
    raw_t = args.target.strip()
    cand = TARGET_ALIASES.get(raw_t.lower(), normalize_route_tag(raw_t))
    if cand not in opts:
        matches = [o for o in opts if raw_t.lower() in o.lower()]
        if len(matches) == 1:
            cand = matches[0]
        elif len(matches) > 1:
            exact = [o for o in matches if o.lower() == cand.lower()]
            cand = exact[0] if exact else matches[0]
    if cand not in opts:
        tor_hint = (
            tr(
                " (для «🧲 Торренты» разрешены только безопасные P2P-цели: VPN Торренты Авто, VPN Торренты, REJECT, DIRECT)",
                " («🧲 Torrents» allows only safe P2P targets: VPN Torrents Auto, VPN Torrents, REJECT, DIRECT)",
            )
            if group == "🧲 Торренты"
            else ""
        )
        print(
            f"{err_tag()} "
            + tr(
                f"Цель '{args.target}' недоступна в группе '{group}'. Доступно: {', '.join(opts[:10])}{tor_hint}",
                f"Target '{args.target}' is unavailable in group '{group}'. Available: {', '.join(opts[:10])}{tor_hint}",
            ),
            file=sys.stderr,
        )
        return 1

    enc_g = urllib.parse.quote(group, safe="")
    api_req("PUT", f"/proxies/{enc_g}", body={"name": cand}, timeout=3.0)
    post_app_notification()
    res = {"ok": True, "group": group, "target": cand}
    if args.json:
        print(json.dumps(res, ensure_ascii=False))
    else:
        print(f"[OK] {group} -> {cand}")
    return 0


def cmd_route_save(args):
    try:
        proxies = get_proxies_map()
    except Exception as e:
        print(f"{err_tag()} {tr('API ядра (9090) недоступен:', 'Core API (9090) unreachable:')} {e}", file=sys.stderr)
        return 1
    selected = {c: normalize_route_tag(proxies[c]["now"]) for c in CATEGORIES if c in proxies and proxies[c].get("now")}
    if not selected:
        print(f"{err_tag()} {tr('Нет активных категорий для сохранения.', 'No active categories to save.')}", file=sys.stderr)
        return 1

    state = load_config_state()
    prof = get_active_profile(state)
    defaults = dict(prof.get("defaults") or {})
    key_map = {
        "🌍 Мир": "world",
        "🇷🇺 РФ": "ru",
        "🇧🇾 РБ": "by",
        "🇦🇿 АЗ": "az",
        "🎮 Игры": "games",
        "🔔 Push": "push",
        "🧲 Торренты": "torrents",
        "⭐ Исключения": "exceptions",
    }
    for cat, val in selected.items():
        if cat in key_map:
            defaults[key_map[cat]] = normalize_route_tag(val)
    prof["defaults"] = defaults
    save_config_state(state)

    apply_script = resolve_apply_script()
    updated = [str(STATE_JSON)]
    if apply_script.exists():
        subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=True)
        for p in (SUPPORT_DIR / "sing-box.json", SUPPORT_DIR / "mihomo.yaml"):
            if p.exists():
                updated.append(str(p))

    post_app_notification()
    payload = {"ok": True, "saved": selected, "files_updated": updated}
    if args.json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        print(f"[OK] {tr('Дефолты маршрутов сохранены:', 'Route defaults saved:')}", ", ".join(f"{k}={v}" for k, v in selected.items()))
    return 0


def cmd_get(args):
    settings = collect_settings()
    if args.key:
        k = LEGACY_SETTING_ALIASES.get(args.key.lower(), args.key.lower())
        if k not in settings:
            print(
                f"{err_tag()} "
                + tr(
                    f"Неизвестный ключ: {args.key}. Доступны: {', '.join(settings.keys())}",
                    f"Unknown key: {args.key}. Available: {', '.join(settings.keys())}",
                ),
                file=sys.stderr,
            )
            return 1
        val = settings[k]
        if args.json:
            print(json.dumps({k: val}, ensure_ascii=False))
        else:
            print(("on" if val else "off") if isinstance(val, bool) else str(val))
        return 0
    if args.json:
        print(json.dumps(settings, ensure_ascii=False, indent=2))
    else:
        for k, v in settings.items():
            print(f"  {k:20} {('on' if v else 'off') if isinstance(v, bool) else v}")
    return 0


def cmd_set(args):
    global CLI_LANG
    raw_key = args.key.strip().lower()
    key = LEGACY_SETTING_ALIASES.get(raw_key, raw_key)
    raw_val = args.value.strip()

    if key in BOOL_SETTINGS:
        try:
            bval = parse_bool(raw_val)
        except ValueError as e:
            print(f"{err_tag()} {e}", file=sys.stderr)
            return 1
        dkey, _ = BOOL_SETTINGS[key]
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, dkey, "-bool", "true" if bval else "false"], check=True)
            if key == "vpn-fallback-vps":
                for legacy_k in ("shytokryto.chainFallbackToDirectAz", "shytokryto.vpnFallbackToAz"):
                    subprocess.run(["defaults", "write", APP_DOMAIN, legacy_k, "-bool", "true" if bval else "false"], check=False)
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        if key == "open-on-launch":
            st["openWindowOnLaunch"] = bval
            save_config_state(st)
        elif isinstance(st.get("profiles"), list):
            prof = get_active_profile(st)
            if key == "auto-fallback":
                prof["autoFallback"] = bval
                save_config_state(st)
                apply_script = resolve_apply_script()
                if apply_script.exists():
                    rc = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
                    if rc != 0:
                        return rc
            elif key == "vpn-fallback-vps":
                prof["vpnFallbackToVps"] = bval
                save_config_state(st)
            elif key == "az-ip-lock":
                prof["strictVpsIpLock"] = bval
                save_config_state(st)
        post_app_notification()
        out = {"ok": True, "key": key, "value": bval}
    elif key in ("auto-generate-profile-name", "always-show-qr"):
        try:
            bval = parse_bool(raw_val)
        except ValueError as e:
            print(f"{err_tag()} {e}", file=sys.stderr)
            return 1
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        if key == "auto-generate-profile-name":
            st["autoGenerateProfileName"] = bval
        else:
            st["alwaysShowQrCodes"] = bval
        save_config_state(st)
        post_app_notification()
        out = {"ok": True, "key": key, "value": bval}
    elif key == "menubar-tint-mode":
        low = raw_val.lower()
        tint_map = {
            "always-colored": ("alwaysColored", "always-colored"),
            "alwayscolored": ("alwaysColored", "always-colored"),
            "colored": ("alwaysColored", "always-colored"),
            "color": ("alwaysColored", "always-colored"),
            "center": ("alwaysColored", "always-colored"),
            "spool": ("alwaysColored", "always-colored"),
            "on": ("alwaysColored", "always-colored"),
            "true": ("alwaysColored", "always-colored"),
            "monochrome": ("monochromeAlerts", "monochrome"),
            "monochrome-alerts": ("monochromeAlerts", "monochrome"),
            "monochromealerts": ("monochromeAlerts", "monochrome"),
            "mono": ("monochromeAlerts", "monochrome"),
            "center-mono": ("monochromeAlerts", "monochrome"),
            "off": ("monochromeAlerts", "monochrome"),
            "false": ("monochromeAlerts", "monochrome"),
            "always-colored-full": ("alwaysColoredFull", "always-colored-full"),
            "alwayscoloredfull": ("alwaysColoredFull", "always-colored-full"),
            "full": ("alwaysColoredFull", "always-colored-full"),
            "full-colored": ("alwaysColoredFull", "always-colored-full"),
            "always-full": ("alwaysColoredFull", "always-colored-full"),
            "monochrome-full": ("monochromeAlertsFull", "monochrome-full"),
            "monochromealertsfull": ("monochromeAlertsFull", "monochrome-full"),
            "monochrome-alerts-full": ("monochromeAlertsFull", "monochrome-full"),
            "full-mono": ("monochromeAlertsFull", "monochrome-full"),
            "mono-full": ("monochromeAlertsFull", "monochrome-full"),
        }
        mapped = tint_map.get(low)
        if not mapped:
            print(f"{err_tag()} Allowed menubar-tint-mode values: always-colored, monochrome, always-colored-full, monochrome-full", file=sys.stderr)
            return 1
        swift_raw, cli_val = mapped
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.menubarTintMode", "-string", swift_raw], check=True)
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        st["menubarTintMode"] = swift_raw
        save_config_state(st)
        post_app_notification()
        out = {"ok": True, "key": key, "value": cli_val}
    elif key == "appearance":
        av = raw_val.lower()
        if av not in ("system", "light", "dark"):
            print(f"{err_tag()} Allowed appearance values: system, light, dark", file=sys.stderr)
            return 1
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.appearance", "-string", av], check=True)
        st = load_config_state()
        st["appearanceMode"] = av
        save_config_state(st)
        post_app_notification()
        out = {"ok": True, "key": key, "value": av}
    elif key == "presence":
        low = raw_val.lower()
        pres_map = {
            "menubar": ("menuBarOnly", "menubar"),
            "menu-bar": ("menuBarOnly", "menubar"),
            "menubaronly": ("menuBarOnly", "menubar"),
            "dock": ("dockOnly", "dock"),
            "dockonly": ("dockOnly", "dock"),
            "both": ("both", "both"),
        }
        mapped_p = pres_map.get(low)
        if not mapped_p:
            print(f"{err_tag()} Allowed presence values: menubar, dock, both", file=sys.stderr)
            return 1
        swift_p, cli_p = mapped_p
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.presenceMode", "-string", swift_p], check=True)
        st = load_config_state()
        st["presenceMode"] = swift_p
        save_config_state(st)
        post_app_notification()
        out = {"ok": True, "key": key, "value": cli_p}
    elif key == "rules-sync-hours":
        try:
            hrs = int(raw_val)
        except ValueError:
            hrs = -1
        if hrs not in (0, 6, 12, 24, 168):
            print(f"{err_tag()} Allowed rules-sync-hours values: 0, 6, 12, 24, 168", file=sys.stderr)
            return 1
        st = load_config_state()
        st["rulesAutoSyncHours"] = hrs
        save_config_state(st)
        post_app_notification()
        out = {"ok": True, "key": key, "value": hrs}
    elif key in ("desktop-notifications", "in-app-notifications"):
        low = raw_val.lower()
        if key == "desktop-notifications":
            norm_map = {"on": "important", "true": "important", "yes": "important", "1": "important", "off": "off", "false": "off", "no": "off", "0": "off", "important": "important", "all": "all"}
            lvl = norm_map.get(low, "")
            if lvl not in ("off", "important", "all"):
                print(f"{err_tag()} Allowed desktop-notifications values: off, important, all", file=sys.stderr)
                return 1
            if not _IS_SANDBOXED and shutil.which("defaults"):
                subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.desktopNotificationLevel", "-string", lvl], check=True)
                subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.desktopNotifications", "-bool", "true" if lvl != "off" else "false"], check=False)
            post_app_notification()
            out = {"ok": True, "key": key, "value": lvl}
        else:
            norm_map = {"on": "all", "true": "all", "yes": "all", "1": "all", "off": "off", "false": "off", "no": "off", "0": "off", "important": "important", "all": "all"}
            lvl = norm_map.get(low, "")
            if lvl not in ("all", "important", "off"):
                print(f"{err_tag()} Allowed in-app-notifications values: all, important, off", file=sys.stderr)
                return 1
            if not _IS_SANDBOXED and shutil.which("defaults"):
                subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.inAppToastLevel", "-string", lvl], check=True)
            post_app_notification()
            out = {"ok": True, "key": key, "value": lvl}
    elif key == "live-ping-interval":
        try:
            secs = int(raw_val)
        except ValueError:
            secs = 0
        if secs not in (30, 60, 120, 300):
            print(f"{err_tag()} {tr('Допустимые интервалы: 30, 60, 120, 300', 'Allowed intervals: 30, 60, 120, 300')}", file=sys.stderr)
            return 1
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.autoPingInterval", "-int", str(secs)], check=True)
        post_app_notification()
        out = {"ok": True, "key": key, "value": secs}
    elif key == "lang":
        lv = raw_val.lower()
        if lv not in ("ru", "en"):
            print(f"{err_tag()} {tr('Допустимые языки: ru, en', 'Allowed languages: ru, en')}", file=sys.stderr)
            return 1
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.lang", "-string", lv], check=True)
        CLI_LANG = lv
        post_app_notification()
        out = {"ok": True, "key": key, "value": lv}
    elif key in ("lan-bypass", "lan-intercept"):
        try:
            parsed = parse_bool(raw_val)
        except ValueError as e:
            print(f"{err_tag()} {e}", file=sys.stderr)
            return 1
        bval = (not parsed) if key == "lan-intercept" else parsed
        flag = "--lan-bypass-on" if bval else "--lan-bypass-off"
        apply_script = resolve_apply_script()
        if not apply_script.exists():
            print(f"{err_tag()} {tr('Скрипт apply.py не найден:', 'apply.py not found:')} {apply_script}", file=sys.stderr)
            return 1
        rc = subprocess.run([sys.executable, str(apply_script), flag], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
        if rc != 0:
            return rc
        post_app_notification()
        out = {"ok": True, "key": "lan-bypass", "value": bval}
    elif key in ("engine", "transport", "mode"):
        apply_script = resolve_apply_script()
        if key == "engine":
            ev = raw_val.lower()
            if ev not in ("sing-box", "mihomo"):
                print(f"{err_tag()} Allowed engines: sing-box, mihomo", file=sys.stderr)
                return 1
            if not apply_script.exists():
                print(f"{err_tag()} {tr('Скрипт apply.py не найден:', 'apply.py not found:')} {apply_script}", file=sys.stderr)
                return 1
            rc = subprocess.run([sys.executable, str(apply_script), "--engine", ev, "--force-restart"], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
            if rc != 0:
                return rc
            out = {"ok": True, "key": "engine", "value": ev}
        elif key == "transport":
            tv = raw_val.lower()
            if tv not in ("tcp", "xhttp"):
                print(f"{err_tag()} Allowed transports: tcp, xhttp", file=sys.stderr)
                return 1
            st = load_config_state()
            if st.get("sshKeyPath"):
                st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
            st["transport"] = tv
            save_config_state(st)
            if apply_script.exists():
                rc = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
                if rc != 0:
                    return rc
            out = {"ok": True, "key": "transport", "value": tv}
        else:
            mv = raw_val.lower()
            if mv not in ("dual", "vps_only", "vpn_only"):
                print(f"{err_tag()} Allowed modes: dual, vps_only, vpn_only", file=sys.stderr)
                return 1
            st = load_config_state()
            if st.get("sshKeyPath"):
                st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
            prof = get_active_profile(st)
            prof["routingMode"] = mv
            save_config_state(st)
            if apply_script.exists():
                rc = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
                if rc != 0:
                    return rc
            out = {"ok": True, "key": "mode", "value": mv}
        post_app_notification()
    elif key == "secondary-country":
        sc = raw_val.strip().upper()
        if sc in ("OFF", "-"):
            sc = "NONE"
        if sc not in SUPPORTED_SECONDARY_COUNTRIES:
            print(f"{err_tag()} Allowed secondary-country values: {', '.join(SUPPORTED_SECONDARY_COUNTRIES)}", file=sys.stderr)
            return 1
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        prof = get_active_profile(st)
        if isinstance(st.get("profiles"), list):
            dirs = [str(x or "").strip().upper() for x in (prof.get("enabledDirections") or []) if str(x or "").strip().upper() in SUPPORTED_DIRECTIONS]
            dirs = [d for d in dirs if d not in ("RU", "BY")]
            if sc in ("RU", "BY"):
                dirs.insert(0, sc)
            prof["enabledDirections"] = dirs
        else:
            st["secondaryCountryCode"] = sc
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            rc = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
            if rc != 0:
                return rc
        post_app_notification()
        out = {"ok": True, "key": "secondary-country", "value": sc}
    elif key == "directions":
        raw_upper = raw_val.strip().upper()
        if raw_upper in ("NONE", "OFF", "-", ""):
            dirs = []
        else:
            tokens = [x.strip().upper() for x in re.split(r"[,;\s]+", raw_upper) if x.strip()]
            bad = [x for x in tokens if x not in SUPPORTED_DIRECTIONS]
            if bad:
                print(f"{err_tag()} Allowed directions: {', '.join(SUPPORTED_DIRECTIONS)} (or NONE)", file=sys.stderr)
                return 1
            dirs = []
            for x in tokens:
                if x not in dirs:
                    dirs.append(x)
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        rt = load_runtime_secrets()
        rt_before = copy.deepcopy(rt)
        _ensure_v2_state(st, rt)
        prof = get_active_profile(st)
        prof["enabledDirections"] = dirs
        save_config_state(st)
        if load_runtime_secrets() != rt_before:
            _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            rc = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
            if rc != 0:
                return rc
        post_app_notification()
        out = {"ok": True, "key": "directions", "value": dirs}
    elif key in ("forbid-direct-ru", "forbid-direct-by", "forbid-direct-az"):
        try:
            bval = parse_bool(raw_val)
        except ValueError as e:
            print(f"{err_tag()} {e}", file=sys.stderr)
            return 1
        dcode = key.rsplit("-", 1)[-1].upper()
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        rt = load_runtime_secrets()
        rt_before = copy.deepcopy(rt)
        _ensure_v2_state(st, rt)
        prof = get_active_profile(st)
        fmap = dict(prof.get("forbidDirectByDirection") or {"RU": True, "BY": True, "AZ": True})
        fmap[dcode] = bval
        prof["forbidDirectByDirection"] = fmap
        if bval:
            defs = dict(prof.get("defaults") or DEFAULT_ROUTES)
            dkey = dcode.lower()
            if str(defs.get(dkey) or "").upper() == "DIRECT":
                has_vpn_route = _has_vpn_configured(st, rt) and str(prof.get("routingMode") or "dual") != "vps_only"
                fb_map = {"RU": "VPN РФ Авто", "BY": "VPN РБ Авто", "AZ": "VPN АЗ Авто"}
                defs[dkey] = fb_map[dcode] if has_vpn_route else "VPS"
                prof["defaults"] = defs
        save_config_state(st)
        if load_runtime_secrets() != rt_before:
            _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            rc = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
            if rc != 0:
                return rc
        post_app_notification()
        out = {"ok": True, "key": key, "value": bval}
    else:
        allowed = ", ".join(
            ["engine", "transport", "mode", "secondary-country", "directions", "forbid-direct-ru", "forbid-direct-by", "forbid-direct-az", "lan-bypass"]
            + list(BOOL_SETTINGS.keys())
            + ["auto-generate-profile-name", "always-show-qr", "menubar-tint-mode", "appearance", "presence", "rules-sync-hours", "desktop-notifications", "in-app-notifications", "live-ping-interval", "lang"]
        )
        print(
            f"{err_tag()} "
            + tr(
                f"Неизвестный ключ '{key}'. Доступны: {allowed}",
                f"Unknown key '{key}'. Available: {allowed}",
            ),
            file=sys.stderr,
        )
        return 1

    if args.json:
        print(json.dumps(out, ensure_ascii=False))
    else:
        v = out["value"]
        disp = ("on" if v else "off") if isinstance(v, bool) else (",".join(v) if isinstance(v, list) else str(v))
        sync_note = tr("синхронизировано с shytokryto.app", "synced with shytokryto.app")
        print(f"[OK] {out['key']} = {disp} ({sync_note})")
    return 0


def cmd_engine(args):
    st = load_config_state()
    cur = str(st.get("coreEngine") or "mihomo")
    if not args.target:
        if args.json:
            print(json.dumps({"engine": cur}, ensure_ascii=False))
        else:
            print(cur)
        return 0
    apply_script = resolve_apply_script()
    if not apply_script.exists():
        print(f"{err_tag()} {tr('Скрипт apply.py не найден:', 'apply.py not found:')} {apply_script}", file=sys.stderr)
        return 1
    rc = subprocess.run([sys.executable, str(apply_script), "--engine", args.target, "--force-restart"], env=sub_env(), capture_output=bool(getattr(args, "json", False))).returncode
    post_app_notification()
    if rc == 0 and args.json:
        print(json.dumps({"ok": True, "engine": args.target}, ensure_ascii=False))
    return rc


def cmd_captive(args):
    action = args.action or "status"
    rem = detect_captive_remaining()
    if action == "status":
        payload = {"active": rem > 0, "remaining_sec": rem}
        if args.json:
            print(json.dumps(payload, ensure_ascii=False))
        else:
            print(f"Captive Wi-Fi: {'ACTIVE (' + str(rem) + 's)' if rem > 0 else 'OFF'}")
        return 0

    enable = action == "on"
    if enable:
        until = int(time.time()) + 300
        tun_alive = bool(detect_tun())
        ok = mutate_desired(lambda d: d.update({
            "resumeAfterCaptive": bool(d.get("enabled", True)) or tun_alive,
            "enabled": False,
            "captiveUntil": until,
        }))
        msg = tr("Гостевой Wi‑Fi открыт на 5 минут (защита вернётся автоматически)", "Captive Wi‑Fi open for 5 minutes (protection auto-restores)")
    else:
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        eng = str(st.get("coreEngine") or "mihomo")
        ok = mutate_desired(lambda d: d.update({
            "enabled": bool(d.get("resumeAfterCaptive", True)),
            "resumeAfterCaptive": False,
            "engine": eng,
            "captiveUntil": 0,
            "killswitchDisabled": False,
            "generation": int(d.get("generation") or 0) + 1,
        }))
        msg = tr("Гостевой режим завершён, защита возвращена", "Captive Wi‑Fi ended, protection restored")
    if not ok:
        print(
            f"{err_tag()} "
            + tr(
                "Системные службы ещё не установлены — открой shytokryto.app → Настройки → Фоновые службы или выполни sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh.",
                "System daemons not installed yet — open shytokryto.app → Settings → Background Daemons or run sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh.",
            ),
            file=sys.stderr,
        )
        return 1
    post_app_notification()
    if args.json:
        print(json.dumps({"ok": True, "active": enable}, ensure_ascii=False))
    else:
        print(f"[OK] {msg}")
    return 0


def cmd_ping(args):
    from concurrent.futures import ThreadPoolExecutor

    try:
        proxies = get_proxies_map()
    except Exception:
        proxies = {}
    targets = [
        ("DIRECT", HTTP_204_URL),
        ("VPS", HTTP_204_URL),
        ("VPS (Fallback SNI)", HTTP_204_URL),
        ("VPS (Hysteria2)", HTTP_204_URL),
        ("VPN Авто", HTTP_204_URL),
        ("VPN Ручной", HTTP_204_URL),
        ("VPN Авто → VPS", HTTP_204_URL),
        ("VPN Ручной → VPS", HTTP_204_URL),
        ("VPN Игры Авто", HTTP_204_URL),
        ("VPN Торренты Авто", HTTP_204_URL),
        ("VPN РФ Авто", RU_HEALTH_URL),
        ("VPN РБ Авто", BY_HEALTH_URL),
        ("VPN АЗ Авто", HTTP_204_URL),
        ("VPN РФ", RU_HEALTH_URL),
        ("VPN РБ", BY_HEALTH_URL),
        ("VPN АЗ", HTTP_204_URL),
        ("VPN Игры", HTTP_204_URL),
        ("VPN Торренты", HTTP_204_URL),
    ]
    active_targets = [
        (name, u) for name, u in targets
        if not (proxies and name != "DIRECT" and name not in proxies)
    ]
    results = {}
    if active_targets:
        with ThreadPoolExecutor(max_workers=min(6, len(active_targets))) as pool:
            futs = {
                name: pool.submit(probe_delay, name, url=u, timeout_ms=4000)
                for name, u in active_targets
            }
            for name, _ in active_targets:
                results[name] = futs[name].result()
    if args.json:
        print(json.dumps(results, ensure_ascii=False, indent=2))
        return 0
    for name, ms in results.items():
        disp = f"{ms} ms" if ms > 0 else "FAIL"
        print(f"  {name:34} {disp}")
    return 0


def cmd_fix(args):
    from concurrent.futures import ThreadPoolExecutor

    cfg = load_config_state()
    prof = get_active_profile(cfg)
    mode = str(prof.get("routingMode") or cfg.get("routingMode") or "dual")
    use_vps = mode != "vpn_only"
    use_vpn = mode != "vps_only"

    try:
        proxies = get_proxies_map()
    except Exception as e:
        print(f"{err_tag()} {tr('API ядра (9090) недоступен:', 'Core API (9090) unreachable:')} {e}", file=sys.stderr)
        return 1

    ru_grp = "VPN РФ Авто" if "VPN РФ Авто" in proxies else "VPN РФ"
    by_grp = "VPN РБ Авто" if "VPN РБ Авто" in proxies else "VPN РБ"
    az_grp = "VPN АЗ Авто" if "VPN АЗ Авто" in proxies else "VPN АЗ"
    has_ru = use_vpn and (ru_grp in proxies)
    has_by = use_vpn and (by_grp in proxies)
    has_az = use_vpn and (az_grp in proxies)

    with ThreadPoolExecutor(max_workers=6) as pool:
        f_dir = pool.submit(probe_delay, "DIRECT", url=HTTP_204_URL, timeout_ms=2500)
        f_vpn = pool.submit(probe_delay, "VPN Авто", url=HTTP_204_URL, timeout_ms=3000) if (use_vpn and "VPN Авто" in proxies) else None
        f_ru = pool.submit(probe_delay, ru_grp, url=RU_HEALTH_URL, timeout_ms=3000) if has_ru else None
        f_by = pool.submit(probe_delay, by_grp, url=BY_HEALTH_URL, timeout_ms=3000) if has_by else None
        f_az = pool.submit(probe_delay, az_grp, url=HTTP_204_URL, timeout_ms=3000) if has_az else None
        f_vps = pool.submit(probe_delay, "VPS", url=HTTP_204_URL, timeout_ms=3500) if (use_vps and "VPS" in proxies) else None
        f_hy2 = pool.submit(probe_delay, "VPS (Hysteria2)", url=HTTP_204_URL, timeout_ms=3500) if (use_vps and "VPS (Hysteria2)" in proxies) else None
        f_ch = pool.submit(probe_delay, "VPN Авто → VPS", url=HTTP_204_URL, timeout_ms=4000) if (use_vps and use_vpn and "VPN Авто → VPS" in proxies) else None

        direct_ms = f_dir.result()
        if direct_ms <= 0:
            msg = tr("Нет интернета (DIRECT не отвечает)", "No internet (DIRECT unreachable)")
            res = {"ok": False, "reason": "no_internet", "message": msg}
            print(json.dumps(res, ensure_ascii=False) if args.json else f"{err_tag()} {msg}")
            return 1

        vpn_auto = f_vpn.result() if f_vpn else 0
        vpn_ru = f_ru.result() if f_ru else 0
        vpn_by = f_by.result() if f_by else 0
        vpn_az = f_az.result() if f_az else 0
        vps_primary = f_vps.result() if f_vps else 0
        vps_hy2 = f_hy2.result() if f_hy2 else 0
        chain = f_ch.result() if f_ch else 0

    regional_ok = (not has_ru or vpn_ru > 0) and (not has_by or vpn_by > 0) and (not has_az or vpn_az > 0)
    already_ok = True
    if use_vpn and (vpn_auto <= 0 or not regional_ok):
        already_ok = False
    if use_vps and vps_primary <= 0 and vps_hy2 <= 0:
        already_ok = False
    if use_vps and use_vpn and chain <= 0:
        already_ok = False

    if already_ok:
        delays = {"DIRECT": direct_ms}
        if use_vps:
            delays["VPS"] = vps_primary
            if "VPS (Hysteria2)" in proxies:
                delays["VPS (Hysteria2)"] = vps_hy2
        if use_vpn:
            delays["VPN Авто"] = vpn_auto
            if has_ru:
                delays[ru_grp] = vpn_ru
            if has_by:
                delays[by_grp] = vpn_by
            if has_az:
                delays[az_grp] = vpn_az
        if use_vps and use_vpn:
            delays["VPN Авто → VPS"] = chain
        res = {"ok": True, "already_healthy": True, "actions": [], "delays": delays}
        if args.json:
            print(json.dumps(res, ensure_ascii=False, indent=2))
        else:
            print("[OK] " + tr("Все активные маршруты здоровы", "All active routes are healthy"))
        return 0

    actions = []
    if use_vpn and (vpn_auto <= 0 or not regional_ok):
        refreshed_mh_http = False
        if str(cfg.get("coreEngine") or "mihomo") == "mihomo":
            if _refresh_mihomo_providers(timeout=9.0):
                actions.append("refreshed_mihomo_provider")
                refreshed_mh_http = True
        if not refreshed_mh_http:
            apply_script = resolve_apply_script()
            if apply_script.exists():
                subprocess.run([sys.executable, str(apply_script), "--refresh-sub", "--force-restart"], env=sub_env(), capture_output=True)
                actions.append("refreshed_subscription")
                time.sleep(1.2)

    if use_vpn:
        for grp, u in [
            ("VPN Быстрый Авто", HTTP_204_URL),
            ("VPN Резерв Авто", HTTP_204_URL),
            ("VPN (БС) Авто", HTTP_204_URL),
            ("VPN Игры Авто", HTTP_204_URL),
            ("VPN Торренты Авто", HTTP_204_URL),
            ("VPN РФ Авто", RU_HEALTH_URL),
            ("VPN РБ Авто", BY_HEALTH_URL),
            ("VPN АЗ Авто", HTTP_204_URL),
        ]:
            if grp not in proxies:
                continue
            enc_g = urllib.parse.quote(grp, safe="")
            enc_u = urllib.parse.quote(u, safe="")
            try:
                api_req("GET", f"/group/{enc_g}/delay?timeout=3500&url={enc_u}", timeout=5.0)
            except Exception:
                pass
        actions.append("reelected_auto_groups")
        if vpn_auto <= 0 and "VPN Авто" in proxies:
            vpn_auto = probe_delay("VPN Авто", url=HTTP_204_URL, timeout_ms=3000)
        if has_ru and vpn_ru <= 0:
            vpn_ru = probe_delay(ru_grp, url=RU_HEALTH_URL, timeout_ms=3000)
        if has_by and vpn_by <= 0:
            vpn_by = probe_delay(by_grp, url=BY_HEALTH_URL, timeout_ms=3000)
        if has_az and vpn_az <= 0:
            vpn_az = probe_delay(az_grp, url=HTTP_204_URL, timeout_ms=3000)

    vps_primary = vps_primary if vps_primary > 0 else (probe_delay("VPS", url=HTTP_204_URL, timeout_ms=3500) if use_vps else 0)
    if use_vps and vps_primary <= 0 and vps_hy2 <= 0 and "VPS (Hysteria2)" in proxies:
        vps_hy2 = probe_delay("VPS (Hysteria2)", url=HTTP_204_URL, timeout_ms=3500)
    if use_vps and use_vpn:
        chain = probe_delay("VPN Авто → VPS", url=HTTP_204_URL, timeout_ms=4000)
        if vps_primary > 0 and chain <= 0:
            try:
                proxies = get_proxies_map()
                dial_grp = proxies.get("VPN Авто (VPS)") or {}
                cands = [x for x in (dial_grp.get("all") or []) if x != "VPN Авто" and not is_excluded(x)]
                cur = dial_grp.get("now")
                for c in cands[:12]:
                    if c == cur:
                        continue
                    api_req("PUT", "/proxies/" + urllib.parse.quote("VPN Авто (VPS)", safe=""), body={"name": c}, timeout=2.5)
                    time.sleep(0.1)
                    d = probe_delay("VPN Авто → VPS", url=HTTP_204_URL, timeout_ms=3500)
                    if d > 0:
                        chain = d
                        actions.append(f"switched_vps_dialer:{c}")
                        break
            except Exception:
                pass

    post_app_notification()
    regional_ok_now = (not has_ru or vpn_ru > 0) and (not has_by or vpn_by > 0) and (not has_az or vpn_az > 0)
    ok_now = ((chain > 0 or vps_primary > 0 or vps_hy2 > 0) if use_vps else (vpn_auto > 0)) and regional_ok_now
    delays = {"DIRECT": direct_ms}
    if use_vps:
        delays["VPS"] = vps_primary
        if "VPS (Hysteria2)" in proxies:
            delays["VPS (Hysteria2)"] = vps_hy2
    if use_vpn:
        delays["VPN Авто"] = vpn_auto
        if has_ru:
            delays[ru_grp] = vpn_ru
        if has_by:
            delays[by_grp] = vpn_by
        if has_az:
            delays[az_grp] = vpn_az
    if use_vps and use_vpn:
        delays["VPN Авто → VPS"] = chain
    res = {
        "ok": ok_now,
        "already_healthy": False,
        "actions": actions,
        "delays": delays,
    }
    if args.json:
        print(json.dumps(res, ensure_ascii=False, indent=2))
    else:
        act_str = ", ".join(actions) or "check"
        print(f"[{'OK' if ok_now else 'WARN'}] {act_str}")
    return 0 if ok_now else 1


def _harden_permissions_and_agent(install_brew_lock=False, rebuild_configs=True):
    actions_done = []
    SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    os.chmod(SUPPORT_DIR, 0o700)
    for sub_d in (SUPPORT_DIR / "rules", SUPPORT_DIR / "backups", CONFIG_DIR):
        if sub_d.exists():
            os.chmod(sub_d, 0o700)
    priv_files = [
        "config_state.json", "secrets.vault", "secrets_runtime.json",
        "sing-box.json", "mihomo.yaml", "provider_cache.json",
        "provider_status.json", "rules_status.json", "vps_health.json",
        "dep_updates_status.json", "app_update_status.json", "ui_state.json",
        "ui_nav_request.json", "v2fly_index_cache.json", "cache.db",
    ]
    for fn in priv_files:
        fp = SUPPORT_DIR / fn
        if fp.exists():
            os.chmod(fp, 0o600)
    for pc in SUPPORT_DIR.glob("provider_cache*.json"):
        if pc.is_file():
            os.chmod(pc, 0o600)
    vk = CONFIG_DIR / "vault.key"
    if vk.exists():
        os.chmod(vk, 0o600)
    actions_done.append("permissions_0700_0600")

    rt = load_runtime_secrets()
    rt_changed = False
    if not str(rt.get("clashApiSecret") or "").strip():
        rt["clashApiSecret"] = secrets.token_hex(32)
        save_runtime_secrets(rt)
        rt_changed = True
        actions_done.append("generated_clash_api_secret")
    if rt_changed or not (SUPPORT_DIR / "secrets.vault").exists():
        if _sync_vault_from_runtime():
            actions_done.append("synced_secrets_vault")

    if install_brew_lock and not _IS_SANDBOXED:
        zshrc_p = _REAL_HOME / ".zshrc"
        try:
            ztxt = zshrc_p.read_text(encoding="utf-8", errors="ignore") if zshrc_p.exists() else ""
            need_casks = "HOMEBREW_FORBIDDEN_CASKS" not in ztxt
            need_formulae = "HOMEBREW_FORBIDDEN_FORMULAE" not in ztxt
            if need_casks or need_formulae:
                lines_add = ["", "# === SHYTOKRYTO HOMEBREW LOCK ==="]
                if need_casks:
                    lines_add.append('export HOMEBREW_FORBIDDEN_CASKS="lulu"')
                if need_formulae:
                    lines_add.append('export HOMEBREW_FORBIDDEN_FORMULAE="sing-box mihomo"')
                new_z = (ztxt.rstrip("\n") + "\n" + "\n".join(lines_add) + "\n") if ztxt else ("\n".join(lines_add).lstrip("\n") + "\n")
                zshrc_p.write_text(new_z, encoding="utf-8")
                actions_done.append("installed_brew_lock")
        except Exception:
            pass
        brew_bin = shutil.which("brew") or next((p for p in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew") if os.path.exists(p)), "")
        if brew_bin:
            b_env = _brew_env(auto_update=False)
            for pkg in ("sing-box", "mihomo"):
                r_lst = subprocess.run([brew_bin, "list", "--formula", pkg], env=b_env, capture_output=True)
                if r_lst.returncode == 0:
                    subprocess.run([brew_bin, "pin", pkg], env=b_env, capture_output=True)
            actions_done.append("pinned_brew_engines")

    if not _IS_SANDBOXED:
        usr_app = _REAL_HOME / "Applications/shytokryto.app"
        sys_app = pathlib.Path("/Applications/shytokryto.app")
        if install_brew_lock and usr_app.exists() and sys_app.exists():
            if os.access("/Applications", os.W_OK):
                shutil.rmtree(usr_app, ignore_errors=True)
                if not usr_app.exists():
                    actions_done.append("removed_duplicate_app")
            else:
                shutil.rmtree(sys_app, ignore_errors=True)
                if not sys_app.exists():
                    actions_done.append("removed_duplicate_app")
        health_dst = pathlib.Path.home() / "Library/LaunchAgents/local.shytokryto.healthcheck.plist"
        health_cands = [
            (REPO_DIR / "macos/daemons/local.shytokryto.healthcheck.plist") if REPO_DIR else None,
            pathlib.Path("/Applications/shytokryto.app/Contents/Resources/daemons/local.shytokryto.healthcheck.plist"),
            _REAL_HOME / "Applications/shytokryto.app/Contents/Resources/daemons/local.shytokryto.healthcheck.plist",
        ]
        health_src = next((c for c in health_cands if c and c.exists()), None)
        health_needs_sync = bool(
            health_src and health_src.exists()
            and (not health_dst.exists() or health_dst.read_bytes() != health_src.read_bytes())
        )
        if health_needs_sync:
            health_dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(health_src, health_dst)
            health_dst.chmod(0o644)
            uid = os.getuid()
            subprocess.run(["launchctl", "bootout", f"gui/{uid}/local.shytokryto.healthcheck"], capture_output=True)
            subprocess.run(["launchctl", "bootstrap", f"gui/{uid}", str(health_dst)], capture_output=True)
            actions_done.append("installed_healthcheck_agent")

    if rebuild_configs:
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script), "--force-restart"], env=sub_env(), capture_output=True)
            actions_done.append("rebuilt_configs")
    return actions_done


def _run_diag_fix_action(action_id, quiet=False):
    if action_id == "rules_sync":
        rs = resolve_rules_sync_script()
        if not rs.exists():
            return False, tr("Скрипт rules_sync.py не найден", "rules_sync.py not found")
        rc = subprocess.run([sys.executable, str(rs)], env=sub_env(), capture_output=True).returncode
        return (rc == 0), ("synced" if rc == 0 else "rules_sync failed")

    if action_id in ("subs", "refresh_subs"):
        apply_script = resolve_apply_script()
        if not apply_script.exists():
            return False, tr("Скрипт apply.py не найден", "apply.py not found")
        rc = subprocess.run([sys.executable, str(apply_script), "--refresh-sub", "--force-restart"], env=sub_env(), capture_output=True).returncode
        return (rc == 0), ("subscriptions refreshed" if rc == 0 else "apply failed")

    if action_id == "fix_core":
        if not _IS_SANDBOXED and not _flush_dns_via_daemon():
            subprocess.run(["dscacheutil", "-flushcache"], capture_output=True)
            if subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode == 0:
                subprocess.run(["sudo", "killall", "-HUP", "mDNSResponder"], capture_output=True)
        apply_script = resolve_apply_script()
        if not apply_script.exists():
            return False, tr("Скрипт apply.py не найден", "apply.py not found")
        rc = subprocess.run([sys.executable, str(apply_script), "--force-restart"], env=sub_env(), capture_output=True).returncode
        return (rc == 0), ("core rebuilt & reloaded" if rc == 0 else "core rebuild failed")

    if action_id in ("fix_permissions", "harden_perms"):
        done = _harden_permissions_and_agent(install_brew_lock=False)
        return True, ", ".join(done)

    if action_id == "fix_guard_agent":
        done = _harden_permissions_and_agent(install_brew_lock=True)
        return True, ", ".join(done)

    if action_id == "fix_cli_mcp":
        st_cm = _install_cli_launcher_and_path(anchor_file=__file__)
        ok_cm = bool(st_cm.get("cliInstalled") and st_cm.get("pathConfigured"))
        return ok_cm, f"CLI launcher & PATH ready ({st_cm.get('launcherPath')})"

    if action_id == "vps_sync":
        st_cur = load_config_state()
        rt_cur = load_runtime_secrets()
        ok_s, msg_s = _push_subgen_state_to_vps(st_cur, rt=rt_cur)
        return ok_s, msg_s

    if action_id == "ks_on":
        rc = cmd_simple("ks", "on", quiet=quiet)
        return (rc == 0), "Kill Switch enabled"

    if action_id == "ks_off":
        rc = cmd_simple("ks", "off", quiet=quiet)
        return (rc == 0), "Kill Switch disabled"

    if action_id == "enable_tunnel":
        rc = cmd_simple("on", quiet=quiet)
        return (rc == 0), "Tunnel enabled"

    if action_id == "fix_routes":
        with contextlib.redirect_stdout(io.StringIO()):
            rc = cmd_fix(argparse.Namespace(json=True))
        return (rc == 0), "routes healed"

    if action_id == "vps_update":
        with contextlib.redirect_stdout(io.StringIO()):
            rc = cmd_vps(argparse.Namespace(vps_cmd="update", clean_only=False, json=True))
        return (rc == 0), "VPS updated"

    if action_id in ("install_daemons", "install_ks"):
        if _IS_SANDBOXED:
            return False, tr("Пропущено в изолированной песочнице", "Skipped in isolated sandbox")
        inst_cands = [
            (REPO_DIR / "macos/daemons/install.sh") if REPO_DIR else None,
            pathlib.Path("/Applications/shytokryto.app/Contents/Resources/daemons/install.sh"),
            _REAL_HOME / "Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
        ]
        inst_sh = next((c for c in inst_cands if c and c.exists()), None)
        if inst_sh and inst_sh.exists() and subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode == 0:
            rc = subprocess.run(["sudo", "bash", str(inst_sh)], capture_output=True).returncode
            return (rc == 0), "daemons installed"
        return False, tr(
            "Требуется sudo — открой shytokryto.app → Настройки → Фоновые службы или выполни sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
            "Requires sudo — open shytokryto.app → Settings → Background Daemons or run sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
        )

    if action_id == "browsers":
        buf_out = io.StringIO()
        buf_err = io.StringIO()
        with contextlib.redirect_stdout(buf_out), contextlib.redirect_stderr(buf_err):
            rc = cmd_browser(argparse.Namespace(browser_cmd="policy", target="all", state="on", json=True))
        if rc == 0:
            return True, tr("Политики приватности применены ко всем найденным браузерам", "Privacy policies applied to all detected browsers")
        err_detail = buf_err.getvalue().strip() or tr("Сторонние браузеры не найдены или не удалось применить политики", "No supported browsers found or failed to apply policies")
        return False, err_detail

    return False, tr(f"Неизвестное действие: {action_id}", f"Unknown action: {action_id}")


def cmd_diag(args):
    diag_script = resolve_diag_script()
    if not diag_script.exists():
        print(f"{err_tag()} {tr('Скрипт диагностики не найден:', 'Diagnostics script not found:')} {diag_script}", file=sys.stderr)
        return 1

    fix_target = getattr(args, "fix", None)
    if not fix_target:
        cmd = [sys.executable, str(diag_script), "--lang", CLI_LANG]
        if getattr(args, "json", False):
            cmd.append("--json")
        return subprocess.run(cmd, env=sub_env()).returncode

    res = subprocess.run([sys.executable, str(diag_script), "--lang", CLI_LANG, "--json"], env=sub_env(), text=True, capture_output=True)
    if res.returncode != 0 or "{" not in (res.stdout or ""):
        print(f"{err_tag()} {tr('Не удалось получить отчёт диагностики', 'Failed to run diagnostics')}", file=sys.stderr)
        return 1
    diag_data = json.loads(res.stdout[res.stdout.index("{"):])
    items = diag_data.get("items") or []

    known_actions = {
        "fix_permissions", "fix_guard_agent", "fix_cli_mcp", "rules_sync", "subs", "ks_on", "ks_off", "enable_tunnel",
        "fix_core", "fix_routes", "vps_sync", "vps_update", "install_daemons", "install_ks", "browsers",
    }
    interactive_actions = {"vps", "settings"}
    ordered_priority = [
        "fix_permissions", "fix_guard_agent", "fix_cli_mcp", "rules_sync", "subs", "ks_on", "ks_off", "enable_tunnel",
        "fix_core", "fix_routes", "vps_sync", "vps_update", "install_daemons", "install_ks", "browsers",
    ]

    selected_actions = []
    if fix_target == "all":
        for it in items:
            if it.get("status") not in ("warn", "err"):
                continue
            act = str(it.get("action") or "").strip()
            if (act in known_actions or act in interactive_actions) and act not in selected_actions:
                selected_actions.append(act)
    else:
        q = str(fix_target).strip()
        for it in items:
            item_id = str(it.get("id") or "")
            item_act = str(it.get("action") or "")
            fa_ids = [str(fa.get("id") or "") for fa in (it.get("fixActions") or []) if isinstance(fa, dict)]
            if q == item_id or q == item_act or q in fa_ids:
                act = q if q in known_actions else item_act
                if act and act not in selected_actions:
                    selected_actions.append(act)
        if not selected_actions and q in known_actions:
            selected_actions.append(q)
        if not selected_actions:
            print(f"{err_tag()} {tr(f'Проверка или действие не найдено: {q}', f'Diagnostic check or action not found: {q}')}", file=sys.stderr)
            return 1

    selected_actions.sort(key=lambda a: ordered_priority.index(a) if a in ordered_priority else 99)

    as_json = bool(getattr(args, "json", False))
    applied = []
    skipped = []
    errors = []
    for act in selected_actions:
        if act in ("vps", "settings"):
            skipped.append({"action": act, "reason": "interactive_ui_only"})
            continue
        if as_json:
            with contextlib.redirect_stdout(io.StringIO()):
                ok, msg = _run_diag_fix_action(act, quiet=True)
        else:
            ok, msg = _run_diag_fix_action(act, quiet=False)
        if ok:
            applied.append({"action": act, "message": msg})
        elif act in ("install_daemons", "install_ks", "browsers"):
            skipped.append({"action": act, "reason": msg})
        else:
            errors.append({"action": act, "message": msg})

    if applied:
        post_app_notification()

    payload = {
        "ok": len(errors) == 0,
        "target": fix_target,
        "applied": applied,
        "skipped": skipped,
        "errors": errors,
    }
    if getattr(args, "json", False):
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        if not selected_actions:
            print("[OK] " + tr("Автоисправления не требуются — все проверяемые пункты в норме", "No auto-fixes needed — diagnostics healthy"))
        for a in applied:
            print(f"[OK] {a['action']}: {a['message']}")
        for s in skipped:
            print(f"[INFO] {s['action']}: {s['reason']}")
        for e in errors:
            print(f"{err_tag()} {e['action']}: {e['message']}", file=sys.stderr)
    return 0 if len(errors) == 0 else 1


def _parse_ver_tuple(v):
    nums = [int(x) for x in re.findall(r"\d+", str(v or ""))]
    return tuple(nums[:3]) if nums else (0,)


def _find_bin(name):
    for p in (f"/opt/homebrew/bin/{name}", f"/usr/local/bin/{name}"):
        if pathlib.Path(p).exists():
            return p
    return shutil.which(name) or ""


def _read_singbox_version():
    b = _find_bin("sing-box")
    if not b:
        return ""
    res = subprocess.run([b, "version"], text=True, capture_output=True)
    first = ((res.stdout or "").splitlines() or [""])[0]
    m = re.search(r"(\d+\.\d+\.\d+)", first)
    return m.group(1) if m else ""


def _read_mihomo_version():
    b = _find_bin("mihomo")
    if not b:
        return ""
    res = subprocess.run([b, "-v"], text=True, capture_output=True)
    first = ((res.stdout or "").splitlines() or [""])[0]
    m = re.search(r"v?(\d+\.\d+\.\d+)", first)
    return m.group(1) if m else ""


def _read_app_version(app_name):
    for root in (pathlib.Path.home() / "Applications", pathlib.Path("/Applications")):
        plist_p = root / app_name / "Contents/Info.plist"
        if plist_p.exists():
            try:
                info = plistlib.loads(plist_p.read_bytes())
                return str(info.get("CFBundleShortVersionString") or info.get("CFBundleVersion") or "").strip()
            except Exception:
                pass
    if app_name == "shytokryto.app" and REPO_DIR and (REPO_DIR / "VERSION").exists():
        try:
            return (REPO_DIR / "VERSION").read_text(encoding="utf-8").strip()
        except Exception:
            pass
    return ""


def _fetch_github_latest(repo):
    url = f"https://api.github.com/repos/{repo}/releases/latest"
    req = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json", "User-Agent": f"shytokryto/{CLI_VERSION}"})
    try:
        with urllib.request.urlopen(req, timeout=6.0) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            tag = str(data.get("tag_name") or "").strip().lstrip("vV")
            return tag, str(data.get("html_url") or "")
    except Exception:
        return "", ""


def _detect_git_remote_repo():
    if _IS_SANDBOXED:
        return ""
    if not REPO_DIR or not (REPO_DIR / ".git").exists():
        return ""
    try:
        r = subprocess.run(["git", "-C", str(REPO_DIR), "remote", "get-url", "origin"], text=True, capture_output=True, timeout=3)
        if r.returncode != 0:
            return ""
        raw = (r.stdout or "").strip()
        m = re.search(r"[:/]([^/\s]+/[^/\s]+?)(?:\.git)?$", raw)
        if m and "/" in m.group(1):
            return m.group(1)
    except Exception:
        pass
    return ""


def _resolve_update_repo(state):
    repo = str((state or {}).get("updateRepo") or "twelve-months/shytokryto").strip()
    if repo in ("", "shytokryto/shytokryto", "twelve-months/shytokryto"):
        det = _detect_git_remote_repo()
        if det:
            return det
    return "twelve-months/shytokryto" if repo == "shytokryto/shytokryto" else repo


def _fetch_app_release_doc(state, rt):
    repo = _resolve_update_repo(state)
    if "/" not in repo:
        return None, "public", tr("Не указан репозиторий GitHub (owner/repo)", "Invalid GitHub repository (owner/repo)")
    use_gh = bool(state.get("privateRepoUseGhCli", True))
    token = str(rt.get("githubUpdateToken") or state.get("githubUpdateToken") or "").strip()

    if use_gh:
        gh_bin = _find_bin("gh")
        if gh_bin:
            env = sub_env()
            env["GH_PROMPT_DISABLED"] = "1"
            r = subprocess.run([gh_bin, "api", f"repos/{repo}/releases/latest"], text=True, env=env, capture_output=True, timeout=10)
            if r.returncode == 0 and (r.stdout or "").strip().startswith("{"):
                try:
                    return json.loads(r.stdout), "gh", ""
                except Exception:
                    pass

    url = f"https://api.github.com/repos/{repo}/releases/latest"
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "shytokryto-updater/0.1"}
    auth_used = "public"
    if token:
        headers["Authorization"] = f"Bearer {token}"
        auth_used = "pat"
    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10.0) as resp:
            return json.loads(resp.read().decode("utf-8")), auth_used, ""
    except urllib.error.HTTPError as he:
        return None, auth_used, f"GitHub HTTP {he.code}"
    except Exception:
        return None, auth_used, tr("Нет связи с api.github.com", "Could not reach api.github.com")


def _check_app_update_status(state=None, rt=None):
    if state is None:
        state = load_config_state()
    if rt is None:
        rt = load_runtime_secrets()
    cur_ver = _read_app_version("shytokryto.app") or CLI_VERSION
    rel, auth_used, _err = _fetch_app_release_doc(state, rt)
    now_ts = float(time.time())
    status_p = SUPPORT_DIR / "app_update_status.json"
    prev = {}
    if status_p.exists():
        try:
            prev = json.loads(status_p.read_text(encoding="utf-8"))
        except Exception:
            prev = {}

    if not isinstance(rel, dict):
        doc = {
            "currentVersion": cur_ver,
            "latestVersion": str(prev.get("latestVersion") or ""),
            "releaseNotes": str(prev.get("releaseNotes") or ""),
            "hasUpdate": bool(prev.get("latestVersion")) and _parse_ver_tuple(prev.get("latestVersion")) > _parse_ver_tuple(cur_ver),
            "dmgDownloadUrl": str(prev.get("dmgDownloadUrl") or ""),
            "dmgApiUrl": str(prev.get("dmgApiUrl") or ""),
            "sha256AssetUrl": str(prev.get("sha256AssetUrl") or ""),
            "sha256ApiUrl": str(prev.get("sha256ApiUrl") or ""),
            "sigAssetUrl": str(prev.get("sigAssetUrl") or ""),
            "sigApiUrl": str(prev.get("sigApiUrl") or ""),
            "authMethodUsed": auth_used,
            "lastCheckedAt": now_ts,
        }
        _atomic_write_json(status_p, doc, indent=2, sort_keys=True, mode=0o600)
        return doc

    tag = str(rel.get("tag_name") or "").strip().lstrip("vV")
    body = str(rel.get("body") or "")
    dmg_url, dmg_api = "", ""
    sha_url, sha_api = "", ""
    sig_url, sig_api = "", ""
    for a in (rel.get("assets") or []):
        if not isinstance(a, dict):
            continue
        aname = str(a.get("name") or "")
        br_dl = str(a.get("browser_download_url") or "")
        api_dl = str(a.get("url") or "")
        dl = br_dl or api_dl
        if aname == "shytokryto.dmg" or aname.endswith(".dmg"):
            dmg_url, dmg_api = dl, api_dl
        elif aname == "SHA256SUMS":
            sha_url, sha_api = dl, api_dl
        elif aname == "SHA256SUMS.sig":
            sig_url, sig_api = dl, api_dl

    has_new = bool(tag and _parse_ver_tuple(tag) > _parse_ver_tuple(cur_ver))
    doc = {
        "currentVersion": cur_ver,
        "latestVersion": tag,
        "releaseNotes": body,
        "hasUpdate": has_new,
        "dmgDownloadUrl": dmg_url,
        "dmgApiUrl": dmg_api,
        "sha256AssetUrl": sha_url,
        "sha256ApiUrl": sha_api,
        "sigAssetUrl": sig_url,
        "sigApiUrl": sig_api,
        "authMethodUsed": auth_used,
        "lastCheckedAt": now_ts,
    }
    _atomic_write_json(status_p, doc, indent=2, sort_keys=True, mode=0o600)
    return doc


def _check_brew_update_lock():
    zshrc = pathlib.Path.home() / ".zshrc"
    txt = zshrc.read_text(encoding="utf-8", errors="ignore") if zshrc.exists() else ""
    env_f = os.environ.get("HOMEBREW_FORBIDDEN_FORMULAE", "")
    env_c = os.environ.get("HOMEBREW_FORBIDDEN_CASKS", "")
    formula_locked = ("HOMEBREW_FORBIDDEN_FORMULAE" in txt and "sing-box" in txt and "mihomo" in txt) or ("sing-box" in env_f and "mihomo" in env_f)
    cask_locked = ("HOMEBREW_FORBIDDEN_CASKS" in txt and "lulu" in txt) or ("lulu" in env_c)
    return {"brew_locked": bool(formula_locked and cask_locked), "formulae_locked": formula_locked, "casks_locked": cask_locked}


def _fetch_brew_latest(token, github_repo):
    is_cask = (token == "lulu")
    url = (
        f"https://formulae.brew.sh/api/cask/{token}.json"
        if is_cask
        else f"https://formulae.brew.sh/api/formula/{token}.json"
    )
    req = urllib.request.Request(url, headers={"Accept": "application/json", "User-Agent": f"shytokryto/{CLI_VERSION}"})
    try:
        with urllib.request.urlopen(req, timeout=6.0) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            if is_cask:
                raw_ver = str(data.get("version") or "").split(",", 1)[0].strip().lstrip("vV")
            else:
                raw_ver = str(((data.get("versions") or {}).get("stable")) or "").strip().lstrip("vV")
            if raw_ver:
                return raw_ver, f"https://github.com/{github_repo}/releases/tag/v{raw_ver}"
    except Exception:
        pass
    return _fetch_github_latest(github_repo)


def _collect_dep_updates():
    has_brew = bool(_find_bin("brew"))
    specs = [
        ("sing-box", _read_singbox_version(), "SagerNet/sing-box"),
        ("mihomo", _read_mihomo_version(), "MetaCubeX/mihomo"),
        ("lulu", _read_app_version("LuLu.app"), "objective-see/LuLu"),
    ]
    items = {}
    for key, cur, repo in specs:
        latest, html_url = _fetch_brew_latest(key, repo) if has_brew else _fetch_github_latest(repo)
        upd = bool(cur and latest and _parse_ver_tuple(latest) > _parse_ver_tuple(cur))
        items[key] = {
            "installed": bool(cur),
            "current": cur,
            "latest": latest,
            "update_available": upd,
            "release_url": html_url,
        }
    locks = _check_brew_update_lock()
    checked_at = _write_dep_updates_status(items, locks)
    return items, locks, checked_at


def cmd_updates(args):
    items, locks, checked_at = _collect_dep_updates()
    app_st = _check_app_update_status()
    post_app_notification()
    payload = {
        "checkedAt": checked_at,
        "checkedFormatted": _fmt_ts(checked_at),
        "dependencies": items,
        "app": {
            "current": app_st.get("currentVersion", ""),
            "latest": app_st.get("latestVersion", ""),
            "update_available": bool(app_st.get("hasUpdate")),
        },
        "locks": locks,
    }
    if args.json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return 0
    for key, info in items.items():
        if not info["installed"]:
            st = tr("не установлен", "not installed")
        elif not info["latest"]:
            st = f"v{info['current']} (" + tr("не удалось проверить GitHub", "GitHub check failed") + ")"
        elif info["update_available"]:
            st = f"v{info['current']} -> v{info['latest']} (" + tr("доступно обновление!", "update available!") + ")"
        else:
            st = f"v{info['current']} (" + tr("актуальна", "up to date") + ")"
        print(f"  {key:10} {st}")
    app_cur = payload["app"]["current"] or CLI_VERSION
    app_lat = payload["app"]["latest"]
    if not app_lat:
        app_line = f"v{app_cur} (" + tr("не удалось проверить GitHub", "GitHub check failed") + ")"
    elif payload["app"]["update_available"]:
        app_line = f"v{app_cur} -> v{app_lat} (" + tr("доступно обновление!", "update available!") + ")"
    else:
        app_line = f"v{app_cur} (" + tr("актуальна", "up to date") + ")"
    print(f"  {'app':10} {app_line}")
    print(f"  brew lock: {'ON' if locks['brew_locked'] else 'OFF'} | {tr('проверено', 'checked')}: {_fmt_ts(checked_at)}")
    return 0


def _update_app():
    state = load_config_state()
    rt = load_runtime_secrets()
    st = _check_app_update_status(state, rt)
    cur_v = st.get("currentVersion") or CLI_VERSION
    lat_v = st.get("latestVersion") or ""
    if not lat_v:
        print(f"{err_tag()} {tr('Не удалось получить последний релиз shytokryto с GitHub.', 'Failed to fetch latest shytokryto release from GitHub.')}", file=sys.stderr)
        return False
    if _parse_ver_tuple(cur_v) >= _parse_ver_tuple(lat_v):
        print(f"[OK] app v{cur_v} — " + tr("уже актуален (проверено повторно, перезапуск не требуется)", "already up to date (re-checked, no restart needed)"))
        return True

    dmg_url = str(st.get("dmgDownloadUrl") or "").strip()
    dmg_api = str(st.get("dmgApiUrl") or "").strip()
    sha_url = str(st.get("sha256AssetUrl") or "").strip()
    sha_api = str(st.get("sha256ApiUrl") or "").strip()
    repo = _resolve_update_repo(state)
    tag_name = lat_v if lat_v.startswith("v") else f"v{lat_v}"
    token = str(rt.get("githubUpdateToken") or state.get("githubUpdateToken") or "").strip()
    use_gh = bool(state.get("privateRepoUseGhCli", True))

    if STATE_JSON.exists():
        BACKUPS_DIR.mkdir(parents=True, exist_ok=True)
        os.chmod(BACKUPS_DIR, 0o700)
        snap_p = BACKUPS_DIR / f"pre-app-update-{int(time.time())}.json"
        shutil.copy2(STATE_JSON, snap_p)
        snap_p.chmod(0o600)

    with tempfile.TemporaryDirectory(prefix="shytokryto-update-") as td:
        td_p = pathlib.Path(td)
        dmg_p = td_p / "shytokryto.dmg"
        sums_p = td_p / "SHA256SUMS"
        dl_ok = False
        if use_gh:
            gh_bin = _find_bin("gh")
            if gh_bin:
                env = sub_env()
                env["GH_PROMPT_DISABLED"] = "1"
                r = subprocess.run(
                    [gh_bin, "release", "download", tag_name, "--repo", repo, "--dir", str(td_p), "--pattern", "shytokryto.dmg", "--pattern", "SHA256SUMS*"],
                    env=env,
                    capture_output=True,
                )
                dl_ok = (r.returncode == 0 and dmg_p.exists())

        def _http_dl(u, api_u, dst):
            chosen = api_u if (token and api_u) else u
            if not chosen:
                return False
            hdrs = {"Accept": "application/octet-stream", "User-Agent": "shytokryto-updater/0.1"}
            if token:
                hdrs["Authorization"] = f"Bearer {token}"
            try:
                req = urllib.request.Request(chosen, headers=hdrs)
                with urllib.request.urlopen(req, timeout=120) as resp:
                    dst.write_bytes(resp.read())
                return True
            except Exception:
                return False

        has_sums_asset = bool(sha_url or sha_api)
        if not dl_ok:
            if (not dmg_url and not dmg_api) or not _http_dl(dmg_url, dmg_api, dmg_p):
                print(f"{err_tag()} {tr('Не удалось скачать shytokryto.dmg', 'Failed to download shytokryto.dmg')}", file=sys.stderr)
                return False
            if (not has_sums_asset) or (not _http_dl(sha_url, sha_api, sums_p)):
                print(f"{err_tag()} {tr('Не удалось загрузить SHA256SUMS для проверки обновления', 'Failed to download SHA256SUMS for integrity verification')}", file=sys.stderr)
                return False
        elif not sums_p.exists():
            if (not has_sums_asset) or (not _http_dl(sha_url, sha_api, sums_p)):
                print(f"{err_tag()} {tr('Не удалось загрузить SHA256SUMS для проверки обновления', 'Failed to download SHA256SUMS for integrity verification')}", file=sys.stderr)
                return False

        if not sums_p.exists():
            print(f"{err_tag()} {tr('Файл SHA256SUMS отсутствует — обновление прервано', 'SHA256SUMS missing — update aborted')}", file=sys.stderr)
            return False
        try:
            actual_sha = hashlib.sha256(dmg_p.read_bytes()).hexdigest().lower()
            sums_txt = sums_p.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            print(f"{err_tag()} {tr('Не удалось прочитать SHA256SUMS или DMG для проверки', 'Failed to read SHA256SUMS or DMG for verification')}", file=sys.stderr)
            return False
        exp_sha = ""
        for ln in sums_txt.splitlines():
            parts = ln.split()
            if len(parts) >= 2 and parts[-1].lstrip("*") == "shytokryto.dmg":
                cand_sha = parts[0].strip().lower()
                if re.fullmatch(r"[0-9a-f]{64}", cand_sha):
                    exp_sha = cand_sha
                    break
        if not exp_sha or actual_sha != exp_sha:
            print(f"{err_tag()} {tr('Контрольная сумма SHA-256 не совпала — обновление прервано', 'SHA-256 verification failed — update aborted')}", file=sys.stderr)
            return False

        mnt_p = td_p / "mnt"
        mnt_p.mkdir(parents=True, exist_ok=True)
        att = subprocess.run(["/usr/bin/hdiutil", "attach", str(dmg_p), "-mountpoint", str(mnt_p), "-nobrowse", "-readonly", "-quiet"], capture_output=True)
        if att.returncode != 0:
            print(f"{err_tag()} {tr('Образ DMG повреждён (hdiutil)', 'Damaged DMG image (hdiutil)')}", file=sys.stderr)
            return False
        try:
            src_app = mnt_p / "shytokryto.app"
            if not src_app.exists():
                print(f"{err_tag()} {tr('Внутри DMG не найден shytokryto.app', 'shytokryto.app missing inside DMG')}", file=sys.stderr)
                return False
            if subprocess.run(["/usr/bin/codesign", "--verify", "--deep", str(src_app)], capture_output=True).returncode != 0:
                print(f"{err_tag()} {tr('Проверка целостности пакета не пройдена', 'Bundle integrity check failed')}", file=sys.stderr)
                return False

            usr_app = pathlib.Path.home() / "Applications/shytokryto.app"
            sys_app = pathlib.Path("/Applications/shytokryto.app")
            dst_app = sys_app if ((not _IS_SANDBOXED) and (sys_app.exists() or os.access("/Applications", os.W_OK))) else usr_app
            dst_app.parent.mkdir(parents=True, exist_ok=True)

            def _wait_exit(secs):
                dl = time.monotonic() + secs
                while time.monotonic() < dl:
                    if subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode != 0:
                        return True
                    time.sleep(0.25)
                return subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode != 0

            was_running = subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode == 0
            if was_running:
                subprocess.run(["osascript", "-e", f'if application id "{APP_DOMAIN}" is running then tell application id "{APP_DOMAIN}" to quit'], capture_output=True)
                if not _wait_exit(8):
                    subprocess.run(["pkill", "-x", "shytokryto"], capture_output=True)
                    if not _wait_exit(2):
                        subprocess.run(["pkill", "-9", "shytokryto"], capture_output=True)
                        _wait_exit(2)

            stage_app = dst_app.parent / f".shytokryto-stage-{os.getpid()}.app"
            bak_app = dst_app.parent / f".shytokryto-old-{os.getpid()}.app"
            shutil.rmtree(stage_app, ignore_errors=True)
            shutil.rmtree(bak_app, ignore_errors=True)
            moved_old = False
            try:
                subprocess.run(["/usr/bin/ditto", str(src_app), str(stage_app)], check=True)
                if dst_app.exists():
                    dst_app.rename(bak_app)
                    moved_old = True
                stage_app.rename(dst_app)
            except Exception as exc:
                shutil.rmtree(stage_app, ignore_errors=True)
                if moved_old and bak_app.exists() and not dst_app.exists():
                    try:
                        bak_app.rename(dst_app)
                    except Exception:
                        pass
                print(f"{err_tag()} {tr('Не удалось заменить shytokryto.app:', 'Failed to replace shytokryto.app:')} {exc}", file=sys.stderr)
                return False
            subprocess.run(["xattr", "-rd", "com.apple.quarantine", str(dst_app)], capture_output=True)
            shutil.rmtree(bak_app, ignore_errors=True)

            res_dir = dst_app / "Contents/Resources"
            for name in ("cli.py", "shytokryto_mcp.py", "apply.py", "diag.py", "subgen.py", "rules_sync.py", "_common.py", "vps_ops.py", "VERSION", "99-shytokryto.conf"):
                s = res_dir / name
                if s.exists():
                    d = SUPPORT_DIR / name
                    shutil.copy2(s, d)
                    d.chmod(0o755 if (name.endswith(".py") and name not in ("_common.py", "vps_ops.py")) else 0o644)

            cli_dst = SUPPORT_DIR / "cli.py"
            if cli_dst.exists():
                try:
                    _install_cli_launcher_and_path(anchor_file=str(cli_dst))
                except OSError:
                    pass
                subprocess.run([sys.executable, str(cli_dst), "migrate"], env=sub_env(), capture_output=True)

            if was_running:
                subprocess.run(["open", str(dst_app)], check=False)
        finally:
            subprocess.run(["/usr/bin/hdiutil", "detach", str(mnt_p), "-force", "-quiet"], capture_output=True)

    st["currentVersion"] = lat_v
    st["hasUpdate"] = False
    _atomic_write_json(SUPPORT_DIR / "app_update_status.json", st, indent=2, sort_keys=True, mode=0o600)
    print(f"[OK] app -> v{lat_v}")
    post_app_notification()
    return True


def _update_rules_sync():
    rs = resolve_rules_sync_script()
    if not rs.exists():
        print(f"{err_tag()} {tr('Скрипт rules_sync.py не найден', 'rules_sync.py not found')}", file=sys.stderr)
        return False
    r = subprocess.run([sys.executable, str(rs)], env=sub_env())
    return r.returncode == 0


def _brew_env(auto_update=False):
    env = sub_env()
    cur_path = env.get("PATH", "")
    parts = [p for p in cur_path.split(":") if p]
    for prefix in ("/usr/local/bin", "/opt/homebrew/bin"):
        if prefix not in parts:
            parts.insert(0, prefix)
    env["PATH"] = ":".join(parts)
    env["HOMEBREW_FORBIDDEN_FORMULAE"] = ""
    env["HOMEBREW_FORBIDDEN_CASKS"] = ""
    env["HOMEBREW_NO_INSTALL_CLEANUP"] = "1"
    env["HOMEBREW_NO_ENV_HINTS"] = "1"
    if auto_update:
        env.pop("HOMEBREW_NO_AUTO_UPDATE", None)
        env["HOMEBREW_API_AUTO_UPDATE_SECS"] = "1"
    else:
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
    return env


def _read_brew_available_version(brew, token, env, is_cask=False):
    cmd = [brew, "info", "--json=v2"]
    if is_cask:
        cmd.append("--cask")
    cmd.append(token)
    try:
        r = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=20)
        if r.returncode != 0 or not r.stdout.strip():
            return ""
        data = json.loads(r.stdout)
        if is_cask:
            entry = (data.get("casks") or [{}])[0]
            return str(entry.get("version") or "").split(",", 1)[0].strip().lstrip("vV")
        entry = (data.get("formulae") or [{}])[0]
        return str(((entry.get("versions") or {}).get("stable")) or "").strip().lstrip("vV")
    except Exception:
        return ""


def _verify_sha256_digest(file_path, expected_digest):
    exp = str(expected_digest or "").strip().lower()
    if exp.startswith("sha256:"):
        exp = exp[7:].strip()
    if not exp:
        return True
    if not re.fullmatch(r"[0-9a-f]{64}", exp):
        return False
    try:
        actual = hashlib.sha256(pathlib.Path(file_path).read_bytes()).hexdigest().lower()
        return actual == exp
    except Exception:
        return False


def _select_github_release_asset(token, assets, arch, tag):
    items = [a for a in (assets or []) if isinstance(a, dict) and a.get("name")]
    tag_s = str(tag or "").strip()
    tag_v = tag_s if tag_s.startswith("v") else f"v{tag_s}"
    ver_plain = tag_s.lstrip("vV")
    if token == "mihomo":
        exact = f"mihomo-darwin-{arch}-{tag_v}.gz"
        for a in items:
            if a["name"] == exact:
                return a
        for a in items:
            nm = a["name"]
            if (
                nm.startswith(f"mihomo-darwin-{arch}-v")
                and nm.endswith(".gz")
                and "-go1" not in nm
                and "compatible" not in nm
                and not any(v in nm for v in ("-v1-", "-v2-", "-v3-"))
            ):
                return a
    elif token == "sing-box":
        exact = f"sing-box-{ver_plain}-darwin-{arch}.tar.gz"
        for a in items:
            if a["name"] == exact:
                return a
        for a in items:
            nm = a["name"]
            if f"-darwin-{arch}.tar.gz" in nm and "legacy" not in nm:
                return a
    elif token == "lulu":
        for a in items:
            nm = a["name"]
            if nm.startswith("LuLu") and nm.endswith(".dmg"):
                return a
        for a in items:
            if a["name"].endswith(".dmg"):
                return a
    return None


def _run_admin_shell(cmd_str):
    if subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode == 0:
        return subprocess.run(["sudo", "/bin/bash", "-c", cmd_str]).returncode == 0
    osa = (
        "on run argv\n"
        "  do shell script (item 1 of argv) with administrator privileges\n"
        "end run\n"
    )
    return subprocess.run(["osascript", "-", cmd_str], input=osa, text=True).returncode == 0


def _is_brew_managed(brew, token, is_cask=False):
    if not brew:
        return False
    cmd = [brew, "list", "--cask" if is_cask else "--formula", token]
    return subprocess.run(cmd, env=_brew_env(auto_update=False), capture_output=True).returncode == 0


def _dep_log(msg, err=False):
    stream = sys.stderr if err else sys.stdout
    try:
        print(msg, file=stream, flush=True)
    except (BrokenPipeError, OSError):
        pass


def _install_dep_from_github(token, was_installed=False):
    if _IS_SANDBOXED:
        return False
    repo_map = {
        "sing-box": ("SagerNet/sing-box", _read_singbox_version),
        "mihomo": ("MetaCubeX/mihomo", _read_mihomo_version),
        "lulu": ("objective-see/LuLu", lambda: _read_app_version("LuLu.app")),
    }
    if token not in repo_map:
        return False
    repo, ver_fn = repo_map[token]
    state = load_config_state()
    rt = load_runtime_secrets()
    gh_tok = str(rt.get("githubUpdateToken") or state.get("githubUpdateToken") or "").strip()

    api_url = f"https://api.github.com/repos/{repo}/releases/latest"
    hdrs = {"Accept": "application/vnd.github+json", "User-Agent": f"shytokryto/{CLI_VERSION}"}
    if gh_tok:
        hdrs["Authorization"] = f"Bearer {gh_tok}"
    _dep_log(f"[1/4] {tr(f'Запрашиваю релиз {token} на GitHub ({repo})...', f'Fetching latest {token} release from GitHub ({repo})...')}")
    try:
        with urllib.request.urlopen(urllib.request.Request(api_url, headers=hdrs), timeout=20) as resp:
            rel = json.loads(resp.read().decode("utf-8"))
    except Exception as exc:
        _dep_log(f"{err_tag()} {tr(f'Не удалось получить релиз {token}: {exc}', f'Failed to fetch {token} release: {exc}')}", err=True)
        return False

    tag = str(rel.get("tag_name") or "").strip()
    arch = "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "amd64"
    asset = _select_github_release_asset(token, rel.get("assets") or [], arch, tag)
    if not asset or not asset.get("browser_download_url"):
        _dep_log(f"{err_tag()} {tr(f'Не найден подходящий файл релиза для {token} ({arch}).', f'No matching release asset found for {token} ({arch}).')}", err=True)
        return False

    apply_script = resolve_apply_script()
    with tempfile.TemporaryDirectory(prefix="shytokryto_dep_") as td:
        td_p = pathlib.Path(td)
        os.chmod(td_p, 0o700)
        asset_name = pathlib.Path(asset["name"]).name
        dl_p = td_p / asset_name
        dl_url = str(asset["browser_download_url"])
        dl_hdrs = {"Accept": "application/octet-stream", "User-Agent": f"shytokryto/{CLI_VERSION}"}
        if gh_tok:
            dl_hdrs["Authorization"] = f"Bearer {gh_tok}"
        _dep_log(f"[2/4] {tr(f'Скачиваю {asset_name} через защищённый канал...', f'Downloading {asset_name}...')}")
        try:
            with urllib.request.urlopen(urllib.request.Request(dl_url, headers=dl_hdrs), timeout=120) as resp:
                dl_p.write_bytes(resp.read())
        except Exception as exc:
            _dep_log(f"{err_tag()} {tr(f'Ошибка загрузки {token}: {exc}', f'Download failed for {token}: {exc}')}", err=True)
            return False

        if not _verify_sha256_digest(dl_p, asset.get("digest")):
            _dep_log(f"{err_tag()} {tr(f'Контрольная сумма SHA-256 для {token} не совпала — установка отменена.', f'SHA-256 verification failed for {token} — aborted.')}", err=True)
            return False

        if token in ("mihomo", "sing-box"):
            tmp_bin = td_p / token
            try:
                if token == "mihomo":
                    with gzip.open(dl_p, "rb") as gz:
                        tmp_bin.write_bytes(gz.read())
                else:
                    found_member = None
                    with tarfile.open(dl_p, "r:gz") as tf:
                        for m in tf.getmembers():
                            if m.isfile() and pathlib.PurePosixPath(m.name).name == "sing-box":
                                found_member = m
                                break
                        if not found_member:
                            _dep_log(f"{err_tag()} {tr('В архиве sing-box не найден бинарник.', 'sing-box binary not found inside archive.')}", err=True)
                            return False
                        fobj = tf.extractfile(found_member)
                        if fobj is None:
                            return False
                        tmp_bin.write_bytes(fobj.read())
            except Exception as exc:
                _dep_log(f"{err_tag()} {tr(f'Не удалось распаковать {token}: {exc}', f'Failed to unpack {token}: {exc}')}", err=True)
                return False

            os.chmod(tmp_bin, 0o755)
            subprocess.run(["xattr", "-cr", str(tmp_bin)], capture_output=True)
            v_arg = "version" if token == "sing-box" else "-v"
            if subprocess.run([str(tmp_bin), v_arg], capture_output=True).returncode != 0:
                _dep_log(f"{err_tag()} {tr(f'Проверка скачанного бинарника {token} не прошла.', f'Downloaded {token} binary self-check failed.')}", err=True)
                return False

            dst_dir = pathlib.Path("/usr/local/bin")
            dst_bin = dst_dir / token
            _dep_log(f"[3/4] {tr(f'Устанавливаю {token} в {dst_bin}...', f'Installing {token} to {dst_bin}...')}")
            if dst_dir.is_dir() and os.access(dst_dir, os.W_OK) and (not dst_bin.exists() or os.access(dst_bin, os.W_OK)):
                stage = dst_dir / f".{token}.{os.getpid()}.tmp"
                shutil.copy2(tmp_bin, stage)
                os.chmod(stage, 0o755)
                os.replace(stage, dst_bin)
            else:
                inst_cmd = f"mkdir -p /usr/local/bin && install -m 755 -o root -g wheel {shlex.quote(str(tmp_bin))} {shlex.quote(str(dst_bin))}"
                if not _run_admin_shell(inst_cmd):
                    _dep_log(f"{err_tag()} {tr(f'Не удалось установить {token} в {dst_bin}.', f'Failed to install {token} to {dst_bin}.')}", err=True)
                    return False

            ver = ver_fn() or tag.lstrip("vV")
            active_engine = str(load_config_state().get("coreEngine") or "mihomo").strip().lower()
            if was_installed:
                if token == active_engine and apply_script.exists():
                    subprocess.run([sys.executable, str(apply_script), "--force-restart"], env=sub_env(), check=False)
                elif token != active_engine:
                    _dep_log(
                        f"[3/4] {tr(f'Ядро {active_engine} активно — перезапуск туннеля не требуется', f'Active engine is {active_engine} — tunnel reload not needed')}"
                    )
            _dep_log(f"[4/4] [OK] {token} -> v{ver}")
            post_app_notification()
            return True

        # token == "lulu"
        mnt_p = td_p / "mnt"
        mnt_p.mkdir(parents=True, exist_ok=True)
        att = subprocess.run(["/usr/bin/hdiutil", "attach", str(dl_p), "-mountpoint", str(mnt_p), "-nobrowse", "-readonly", "-quiet"], capture_output=True)
        if att.returncode != 0:
            _dep_log(f"{err_tag()} {tr('Не удалось открыть образ LuLu DMG.', 'Failed to mount LuLu DMG.')}", err=True)
            return False
        try:
            src_app = mnt_p / "LuLu.app"
            if not src_app.exists():
                src_app = next(mnt_p.rglob("LuLu.app"), src_app)
            if not src_app.exists():
                _dep_log(f"{err_tag()} {tr('В образе не найден LuLu.app.', 'LuLu.app not found inside DMG.')}", err=True)
                return False
            dst_app = pathlib.Path("/Applications/LuLu.app")
            _dep_log(f"[3/4] {tr('Устанавливаю LuLu.app в /Applications...', 'Installing LuLu.app to /Applications...')}")
            apps_dir = pathlib.Path("/Applications")
            if os.access(apps_dir, os.W_OK) and (not dst_app.exists() or os.access(dst_app, os.W_OK)):
                if dst_app.exists():
                    shutil.rmtree(dst_app)
                subprocess.run(["ditto", str(src_app), str(dst_app)], check=True)
                subprocess.run(["xattr", "-cr", str(dst_app)], capture_output=True)
            else:
                cp_cmd = (
                    f"rm -rf {shlex.quote(str(dst_app))} && "
                    f"ditto {shlex.quote(str(src_app))} {shlex.quote(str(dst_app))} && "
                    f"xattr -cr {shlex.quote(str(dst_app))}"
                )
                if not _run_admin_shell(cp_cmd):
                    _dep_log(f"{err_tag()} {tr('Не удалось скопировать LuLu.app в /Applications.', 'Failed to copy LuLu.app to /Applications.')}", err=True)
                    return False
        finally:
            det = subprocess.run(["/usr/bin/hdiutil", "detach", str(mnt_p), "-quiet"], capture_output=True)
            if det.returncode != 0:
                subprocess.run(["/usr/bin/hdiutil", "detach", "-force", str(mnt_p), "-quiet"], capture_output=True)

        subprocess.run(["open", "-a", "LuLu"], check=False)
        ver = _read_app_version("LuLu.app") or tag.lstrip("vV")
        _dep_log(f"[4/4] [OK] LuLu -> v{ver}")
        post_app_notification()
        return True


def _update_single_dep(token, brew_state=None):
    if _IS_SANDBOXED:
        return False
    if token == "app":
        return _update_app()
    if token == "rules_sync":
        return _update_rules_sync()

    repo_map = {
        "sing-box": ("SagerNet/sing-box", _read_singbox_version),
        "mihomo": ("MetaCubeX/mihomo", _read_mihomo_version),
        "lulu": ("objective-see/LuLu", lambda: _read_app_version("LuLu.app")),
    }
    cur_v, lat_v = "", ""
    if token in repo_map:
        repo, ver_fn = repo_map[token]
        cur_v = ver_fn()
        lat_v, _ = _fetch_brew_latest(token, repo) if _find_bin("brew") else _fetch_github_latest(repo)
        if cur_v and lat_v and _parse_ver_tuple(cur_v) >= _parse_ver_tuple(lat_v):
            _dep_log(f"[OK] {token} v{cur_v} — " + tr("уже актуален (проверено повторно, перезапуск не требуется)", "already up to date (re-checked, no restart needed)"))
            return True

    brew = shutil.which("brew") or next(
        (p for p in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew") if pathlib.Path(p).exists()),
        "",
    )
    is_cask = (token == "lulu")
    if not brew or (cur_v and not _is_brew_managed(brew, token, is_cask=is_cask)):
        return _install_dep_from_github(token, was_installed=bool(cur_v))

    if brew_state is None:
        brew_state = {"refreshed": False}
    if not brew_state.get("refreshed"):
        _dep_log(f"[0/4] {tr('Обновляю индекс пакетов Homebrew...', 'Refreshing Homebrew package index...')}")
        subprocess.run([brew, "update"], env=_brew_env(auto_update=True), check=False)
        brew_state["refreshed"] = True

    brew_avail = _read_brew_available_version(brew, token, _brew_env(auto_update=False), is_cask=is_cask)
    if cur_v and brew_avail and _parse_ver_tuple(brew_avail) <= _parse_ver_tuple(cur_v):
        if lat_v and _parse_ver_tuple(lat_v) > _parse_ver_tuple(cur_v):
            _dep_log(
                f"{err_tag()} "
                + tr(
                    f"В Homebrew пока доступна только {token} v{brew_avail} (v{lat_v} ещё не собрана).",
                    f"Homebrew only has {token} v{brew_avail} so far (v{lat_v} bottle/cask not yet published).",
                ),
                err=True,
            )
            return False
        _dep_log(f"[OK] {token} v{cur_v} — " + tr("уже актуален (проверено повторно, перезапуск не требуется)", "already up to date (re-checked, no restart needed)"))
        return True

    env_op = _brew_env(auto_update=False)
    apply_script = resolve_apply_script()

    if token in ("sing-box", "mihomo"):
        step_msg = (
            tr(f"Скачиваю {token} заранее через защищённый туннель...", f"Pre-fetching {token} over protected tunnel...")
            if cur_v
            else tr(f"Скачиваю {token} через Homebrew...", f"Downloading {token} via Homebrew...")
        )
        _dep_log(f"[1/4] {step_msg}")
        r_fetch = subprocess.run([brew, "fetch", token], env=env_op)
        if r_fetch.returncode != 0:
            if not cur_v:
                return _install_dep_from_github(token, was_installed=False)
            _dep_log(f"{err_tag()} {tr(f'Не удалось скачать {token} — обновление отменено.', f'Failed to fetch {token} — update aborted.')}", err=True)
            return False
        if cur_v:
            _dep_log(f"[2/4] {tr(f'Обновляю {token} из локального кэша Homebrew...', f'Upgrading {token} from local Homebrew cache...')}")
            subprocess.run([brew, "unpin", token], env=env_op, capture_output=True)
            try:
                r_upg = subprocess.run([brew, "upgrade", token], env=env_op)
                if r_upg.returncode != 0:
                    subprocess.run([brew, "reinstall", token], env=env_op)
            finally:
                subprocess.run([brew, "pin", token], env=env_op, capture_output=True)
        else:
            _dep_log(f"[2/4] {tr(f'Устанавливаю {token} через Homebrew...', f'Installing {token} via Homebrew...')}")
            r_inst = subprocess.run([brew, "install", token], env=env_op)
            subprocess.run([brew, "pin", token], env=env_op, capture_output=True)
            if r_inst.returncode != 0 and not (_read_singbox_version() if token == "sing-box" else _read_mihomo_version()):
                return _install_dep_from_github(token, was_installed=False)
        ver = _read_singbox_version() if token == "sing-box" else _read_mihomo_version()
        if not ver or (cur_v and _parse_ver_tuple(ver) <= _parse_ver_tuple(cur_v)):
            if not cur_v:
                return _install_dep_from_github(token, was_installed=False)
            target_lbl = brew_avail or lat_v or "newer"
            _dep_log(
                f"{err_tag()} "
                + tr(
                    f"{token} остался на v{ver} вместо v{target_lbl}.",
                    f"{token} remained on v{ver} instead of upgrading to v{target_lbl}.",
                ),
                err=True,
            )
            return False
        active_engine = str(load_config_state().get("coreEngine") or "mihomo").strip().lower()
        if cur_v and token == active_engine and apply_script.exists():
            _dep_log(f"[3/4] {tr('Проверяю конфиги и мягко перезапускаю службу ядра...', 'Validating profiles & reloading core daemon...')}")
            subprocess.run([sys.executable, str(apply_script), "--force-restart"], env=env_op, check=False)
        elif cur_v and token != active_engine:
            _dep_log(
                f"[3/4] {tr(f'Ядро {active_engine} активно — перезапуск туннеля не требуется', f'Active engine is {active_engine} — tunnel reload not needed')}"
            )
        else:
            _dep_log(f"[3/4] {tr('Установка завершена', 'Installation verified')}")
        _dep_log(f"[4/4] [OK] {token} -> v{ver}")
        post_app_notification()
        return True

    if token == "lulu":
        _dep_log(f"[1/3] {tr('Скачиваю пакет LuLu заранее через защищённый туннель...', 'Pre-fetching LuLu package while VPN is active...')}")
        r_fetch = subprocess.run([brew, "fetch", "--cask", "lulu"], env=env_op)
        if r_fetch.returncode != 0:
            if not cur_v:
                return _install_dep_from_github(token, was_installed=False)
            _dep_log(f"{err_tag()} {tr('Не удалось скачать lulu — обновление отменено.', 'Failed to fetch lulu — update aborted.')}", err=True)
            return False
        if cur_v:
            _dep_log(f"[2/3] {tr('Обновляю LuLu Firewall...', 'Upgrading LuLu Firewall...')}")
            r_upg = subprocess.run([brew, "upgrade", "--cask", "lulu"], env=env_op)
            if r_upg.returncode != 0:
                subprocess.run([brew, "reinstall", "--cask", "lulu"], env=env_op)
        else:
            _dep_log(f"[2/3] {tr('Устанавливаю LuLu Firewall...', 'Installing LuLu Firewall...')}")
            r_inst = subprocess.run([brew, "install", "--cask", "lulu"], env=env_op)
            if r_inst.returncode != 0 and not _read_app_version("LuLu.app"):
                return _install_dep_from_github(token, was_installed=False)
        ver = _read_app_version("LuLu.app")
        if not ver or (cur_v and _parse_ver_tuple(ver) <= _parse_ver_tuple(cur_v)):
            if not cur_v:
                return _install_dep_from_github(token, was_installed=False)
            target_lbl = brew_avail or lat_v or "newer"
            _dep_log(
                f"{err_tag()} "
                + tr(
                    f"LuLu осталась на v{ver} вместо v{target_lbl}.",
                    f"LuLu remained on v{ver} instead of upgrading to v{target_lbl}.",
                ),
                err=True,
            )
            return False
        for lulu_p in (pathlib.Path("/Applications/LuLu.app"), _REAL_HOME / "Applications/LuLu.app"):
            if lulu_p.exists():
                subprocess.run(["xattr", "-cr", str(lulu_p)], capture_output=True)
        subprocess.run(["open", "-a", "LuLu"], check=False)
        _dep_log(f"[3/3] [OK] LuLu -> v{ver}")
        post_app_notification()
        return True
    return False


def cmd_update(args):
    try:
        if hasattr(signal, "SIGPIPE"):
            signal.signal(signal.SIGPIPE, signal.SIG_IGN)
    except Exception:
        pass
    if args.target == "all":
        targets = ["app", "sing-box", "mihomo", "lulu", "rules_sync"]
    elif args.target == "deps":
        targets = ["sing-box", "mihomo", "lulu"]
    else:
        targets = [args.target]
    ok_all = True
    brew_state = {"refreshed": False}
    for t in targets:
        if not _update_single_dep(t, brew_state=brew_state):
            ok_all = False
    if args.target in ("all", "deps", "sing-box", "mihomo", "lulu"):
        _collect_dep_updates()
    post_app_notification()
    return 0 if ok_all else 1


def cmd_simple(cmd_name, subarg=None, quiet=False):
    apply_script = resolve_apply_script()
    cfg = load_config_state()
    eng = str(cfg.get("coreEngine") or "mihomo")

    if cmd_name == "on":
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=True)
        if not mutate_desired(lambda d: d.update({
            "enabled": True,
            "engine": eng,
            "captiveUntil": 0,
            "killswitchDisabled": False,
            "generation": int(d.get("generation") or 0) + 1,
        })):
            print(
                f"{err_tag()} "
                + tr(
                    "Системные службы не установлены — открой shytokryto.app → Настройки → Фоновые службы или выполни sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh.",
                    "System daemons not installed — open shytokryto.app → Settings → Background Daemons or run sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh.",
                ),
                file=sys.stderr,
            )
            return 1
        for _ in range(15):
            time.sleep(0.3)
            if detect_tun():
                break
        post_app_notification()
        if not quiet:
            print(f"[OK] VPN ({eng}) -> ON ({detect_tun() or 'starting'})")
        return 0

    if cmd_name == "off":
        turn_off_all = bool(subarg)
        if not mutate_desired(lambda d: d.update({
            "enabled": False,
            "captiveUntil": 0,
            **({"killswitchDisabled": True} if turn_off_all else {}),
        })):
            print(f"{err_tag()} {tr('Системные службы не установлены.', 'System daemons not installed.')}", file=sys.stderr)
            return 1
        post_app_notification()
        if not quiet:
            if turn_off_all:
                print(f"[OK] VPN ({eng}) & Kill Switch -> OFF (DIRECT)")
            else:
                print(f"[OK] VPN ({eng}) -> OFF (" + tr("Kill Switch удерживает сеть закрытой; для DIRECT: shytokryto off --all", "Kill Switch keeps network locked; for DIRECT run: shytokryto off --all") + ")")
        return 0

    if cmd_name == "reconnect":
        if not mutate_desired(lambda d: d.update({
            "enabled": True,
            "engine": eng,
            "captiveUntil": 0,
            "generation": int(d.get("generation") or 0) + 1,
        })):
            print(f"{err_tag()} {tr('Системные службы не установлены.', 'System daemons not installed.')}", file=sys.stderr)
            return 1
        post_app_notification()
        if not quiet:
            print(f"[OK] {tr(f'Ядро {eng} переподключено', f'Engine {eng} reconnected')}")
        return 0

    if cmd_name in ("apply", "fix-core"):
        if not apply_script.exists():
            print(f"{err_tag()} {tr('Скрипт apply.py не найден:', 'apply.py not found:')} {apply_script}", file=sys.stderr)
            return 1
        rc = subprocess.run([sys.executable, str(apply_script), "--force-restart"], env=sub_env(), capture_output=quiet).returncode
        post_app_notification()
        return rc

    if cmd_name == "dns-flush":
        if _IS_SANDBOXED:
            if not quiet:
                print(f"[OK] {tr('Кэш DNS сброшен (sandbox)', 'DNS cache flushed (sandbox)')}")
            return 0
        if _flush_dns_via_daemon():
            if not quiet:
                print(f"[OK] {tr('Кэш DNS сброшен (без пароля через системную службу)', 'DNS cache flushed (passwordless via system daemon)')}")
            return 0
        subprocess.run(["dscacheutil", "-flushcache"], capture_output=quiet, check=False)
        if subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode != 0:
            if not quiet:
                print(
                    f"{err_tag()} {tr('Требуется sudo без пароля или установленная служба ядра для перезапуска mDNSResponder.', 'Passwordless sudo or installed system daemon required to signal mDNSResponder.')}",
                    file=sys.stderr,
                )
            return 1
        rc_mdns = subprocess.run(["sudo", "killall", "-HUP", "mDNSResponder"], capture_output=quiet, check=False).returncode
        if not quiet and rc_mdns == 0:
            print(f"[OK] {tr('Кэш DNS сброшен', 'DNS cache flushed')}")
        return rc_mdns

    if cmd_name == "ks":
        if subarg == "status":
            if not quiet:
                print(json.dumps(detect_killswitch(), ensure_ascii=False))
            return 0
        if _IS_SANDBOXED:
            CORE_CTL_DIR.mkdir(parents=True, exist_ok=True)
        if subarg == "on":
            if mutate_desired(lambda d: d.update({
                "killswitchDisabled": False,
                "resetKillswitch": int(d.get("resetKillswitch") or 0) + 1,
            })):
                post_app_notification()
                if not quiet:
                    print("[OK] Kill Switch -> ON")
                return 0
            if _IS_SANDBOXED or subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode != 0:
                if not quiet and not _IS_SANDBOXED:
                    print(
                        f"{err_tag()} "
                        + tr(
                            "Требуется sudo — открой shytokryto.app → Настройки → Фоновые службы или выполни sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
                            "Requires sudo — open shytokryto.app → Settings → Background Daemons or run sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
                        ),
                        file=sys.stderr,
                    )
                return 1
            rc = subprocess.run(["sudo", "sh", "-c", "rm -f /var/db/shytokryto-killswitch.disabled /var/run/shytokryto-killswitch.frozen && touch /var/run/shytokryto-killswitch.reset && pfctl -a com.apple/shytokryto -F all 2>/dev/null || true"], capture_output=quiet).returncode
            post_app_notification()
            return rc
        if subarg == "off":
            if mutate_desired(lambda d: d.update({"killswitchDisabled": True})):
                post_app_notification()
                if not quiet:
                    print("[OK] Kill Switch -> PAUSED")
                return 0
            if _IS_SANDBOXED or subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode != 0:
                if not quiet and not _IS_SANDBOXED:
                    print(
                        f"{err_tag()} "
                        + tr(
                            "Требуется sudo — открой shytokryto.app → Настройки → Фоновые службы или выполни sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
                            "Requires sudo — open shytokryto.app → Settings → Background Daemons or run sudo bash /Applications/shytokryto.app/Contents/Resources/daemons/install.sh",
                        ),
                        file=sys.stderr,
                    )
            rc = subprocess.run(["sudo", "sh", "-c", "touch /var/db/shytokryto-killswitch.disabled && rm -f /var/run/shytokryto-killswitch.frozen /var/run/shytokryto-killswitch.armed && pfctl -a com.apple/shytokryto -F all 2>/dev/null || true"], capture_output=quiet).returncode
            post_app_notification()
            return rc
    return 1


def _split_ssh_target_and_port(raw_target):
    t = str(raw_target or "").strip()
    if not t:
        return "", ""
    user_pfx = ""
    host_part = t
    if "@" in t:
        u, hp = t.split("@", 1)
        user_pfx = f"{u}@"
        host_part = hp
    if host_part.startswith("["):
        if "]:" in host_part:
            pre, pstr = host_part.rsplit(":", 1)
            if pstr.isdigit() and 1 <= int(pstr) <= 65535:
                return f"{user_pfx}{pre.strip('[]')}", pstr
        return t, ""
    if host_part.count(":") == 1:
        h, pstr = host_part.split(":", 1)
        if pstr.isdigit() and 1 <= int(pstr) <= 65535 and h:
            return f"{user_pfx}{h}", pstr
    return t, ""


def _run_ssh_command(
    ssh_target,
    remote_cmd,
    ssh_key="",
    *,
    input_data=None,
    timeout=30,
    connect_timeout=10,
    extra_opts=(),
    retries=1,
):
    clean_target, ssh_port = _split_ssh_target_and_port(ssh_target)
    ssh_bin = shutil.which("ssh") or "/usr/bin/ssh"
    ssh_cmd = [
        ssh_bin,
        "-o", f"ConnectTimeout={int(connect_timeout)}",
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=accept-new",
        *_ssh_mux_opts(),
    ]
    if ssh_port:
        ssh_cmd.extend(["-p", ssh_port])
    if extra_opts:
        ssh_cmd.extend(extra_opts)
    _append_ssh_key_if_exists(ssh_cmd, ssh_key, clean_target)
    ssh_cmd.extend(["--", clean_target, remote_cmd])
    attempts = 1 + max(0, int(retries))
    for attempt in range(attempts):
        try:
            run_kw = {
                "text": True,
                "capture_output": True,
                "timeout": timeout,
                "env": _ssh_env(),
            }
            if input_data is not None:
                run_kw["input"] = input_data
            else:
                run_kw["stdin"] = subprocess.DEVNULL
            res = subprocess.run(ssh_cmd, **run_kw)
            if res.returncode == 255 and attempt + 1 < attempts:
                time.sleep(2)
                continue
            return res
        except subprocess.TimeoutExpired as exc:
            out_s = exc.stdout.decode("utf-8", errors="ignore") if isinstance(exc.stdout, bytes) else (exc.stdout or "")
            return subprocess.CompletedProcess(
                ssh_cmd,
                returncode=124,
                stdout=out_s,
                stderr=f"SSH timeout after {timeout}s",
            )
        except Exception as exc:
            return subprocess.CompletedProcess(ssh_cmd, returncode=1, stdout="", stderr=str(exc))
    return subprocess.CompletedProcess(ssh_cmd, returncode=1, stdout="", stderr="SSH failed")


def get_client_instance_id():
    if INSTANCE_ID_FILE.exists():
        try:
            val = INSTANCE_ID_FILE.read_text(encoding="utf-8").strip().lower()
            if re.fullmatch(r"[a-f0-9]{12,32}", val):
                return val
        except Exception:
            pass
    val = secrets.token_hex(8)
    INSTANCE_ID_FILE.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(INSTANCE_ID_FILE.parent, 0o700)
    except Exception:
        pass
    tmp_f = INSTANCE_ID_FILE.with_name(f".{INSTANCE_ID_FILE.name}.tmp.{os.getpid()}")
    tmp_f.write_text(val + "\n", encoding="utf-8")
    os.chmod(tmp_f, 0o600)
    os.replace(tmp_f, INSTANCE_ID_FILE)
    return val


def _ensure_ssh_config_alias(raw_target, server_ip, cc, ssh_key):
    eff_home = _effective_user_home()
    if _IS_SANDBOXED and eff_home.resolve() == _REAL_HOME.resolve():
        return str(raw_target or "").strip()
    target, ssh_port = _split_ssh_target_and_port(raw_target)
    ip = str(server_ip or "").strip()
    ssh_key = _normalize_portable_ssh_key_path(ssh_key)
    if not ip:
        return target
    host_only = target.split("@", 1)[-1]
    is_unconfigured_bare_alias = bool(target and ("@" not in target) and ("." not in host_only) and (":" not in host_only) and not _has_defined_ssh_host_alias(target))
    is_raw = (not target) or ("@" in target) or (target == ip) or is_unconfigured_bare_alias
    user_part = target.split("@", 1)[0].strip() if "@" in target else "root"
    user_part = user_part or "root"

    ssh_dir = eff_home / ".ssh"
    cfg_p = ssh_dir / "config"
    existing = cfg_p.read_text(encoding="utf-8", errors="ignore") if cfg_p.exists() else ""

    existing_for_ip = ""
    taken = set()
    cur_hosts = []
    cur_hn = ""

    def flush():
        nonlocal existing_for_ip, cur_hosts, cur_hn
        if cur_hosts:
            for h in cur_hosts:
                taken.add(h.lower())
            if cur_hn == ip and not existing_for_ip:
                cand = next((h for h in cur_hosts if "*" not in h and "?" not in h), "")
                if cand:
                    existing_for_ip = cand
        cur_hosts, cur_hn = [], ""

    for ln in existing.splitlines():
        s = ln.strip()
        if not s or s.startswith("#"):
            continue
        parts = s.split()
        if len(parts) < 2:
            continue
        k = parts[0].lower()
        if k == "host":
            flush()
            cur_hosts = parts[1:]
        elif k == "hostname":
            cur_hn = parts[1]
    flush()

    if existing_for_ip:
        return existing_for_ip if is_raw else target
    if not is_raw:
        # Update managed alias HostName in-place if IP changed
        if "# shytokryto managed VPS alias" in existing:
            out_lines = []
            in_target = False
            changed_hn = False
            for ln in existing.splitlines():
                st_ln = ln.strip()
                parts = st_ln.split()
                if parts and parts[0].lower() == "host":
                    in_target = target in parts[1:]
                elif in_target and parts and parts[0].lower() == "hostname" and parts[1] != ip:
                    out_lines.append(f"    HostName {ip}")
                    changed_hn = True
                    continue
                out_lines.append(ln)
            if changed_hn:
                try:
                    bak_p = ssh_dir / "config.shytokryto.bak"
                    if not bak_p.exists():
                        shutil.copy2(cfg_p, bak_p)
                        bak_p.chmod(0o600)
                    cfg_p.write_text("\n".join(out_lines) + "\n", encoding="utf-8")
                    cfg_p.chmod(0o600)
                except Exception:
                    pass
        return target

    cc_clean = str(cc or "").strip().lower()
    base_alias = f"vps-{cc_clean if len(cc_clean) == 2 and cc_clean.isalpha() else 'main'}"
    chosen = base_alias
    idx = 2
    while chosen.lower() in taken:
        chosen = f"{base_alias}-{idx}"
        idx += 1

    try:
        ssh_dir.mkdir(parents=True, exist_ok=True)
        ssh_dir.chmod(0o700)
        bak_p = ssh_dir / "config.shytokryto.bak"
        if cfg_p.exists() and not bak_p.exists():
            shutil.copy2(cfg_p, bak_p)
            bak_p.chmod(0o600)
        alias_key, _ = _resolve_local_ssh_key_path(ssh_key, ssh_target=target)
        lines = [
            "# shytokryto managed VPS alias",
            f"Host {chosen}",
            f"    HostName {ip}",
            f"    User {user_part}",
        ]
        if ssh_port:
            lines.append(f"    Port {ssh_port}")
        lines.extend([
            "    ServerAliveInterval 30",
            "    ServerAliveCountMax 3",
            "    IdentityAgent none",
            "    IdentitiesOnly yes",
        ])
        if alias_key:
            lines.append(f"    IdentityFile {alias_key}")
        block_txt = "\n".join(lines)
        raw_lines = existing.splitlines()
        star_idx = None
        for idx_l, raw_ln in enumerate(raw_lines):
            parts = raw_ln.strip().replace("=", " ").split()
            if len(parts) >= 2 and parts[0].lower() == "host" and "*" in parts[1:]:
                star_idx = idx_l
                break
        if star_idx is not None:
            new_lines = list(raw_lines[:star_idx])
            if new_lines and new_lines[-1].strip():
                new_lines.append("")
            new_lines.append(block_txt)
            new_lines.append("")
            new_lines.extend(raw_lines[star_idx:])
            new_txt = "\n".join(new_lines).strip("\n") + "\n"
        else:
            prefix = existing.strip("\n")
            new_txt = (prefix + "\n\n" + block_txt + "\n") if prefix else (block_txt + "\n")
        cfg_p.write_text(new_txt, encoding="utf-8")
        cfg_p.chmod(0o600)
        return chosen
    except Exception:
        return target


def _sync_active_vps_flat_fields(state, prof, rt=None):
    for k in (
        "serverIp", "visionPort", "xhttpPort", "panelPort", "serverName",
        "vpsCountryCode", "transport", "xhttpPath", "fingerprint",
        "sshTarget", "sshKeyPath",
    ):
        state[k] = str(prof.get(k) or "")
    state["serverPort"] = str(prof.get("visionPort") or "443")
    if rt is not None:
        for sk in (
            "uuid", "publicKey", "shortId", "hy2Password",
            "panel3xuiPath", "panel3xuiUsername", "panel3xuiPassword",
            "remoteSingBoxUrl",
        ):
            rt[sk] = str(prof.get(sk) or "")


_VPS_TELEMETRY_PY = VPS_TELEMETRY_PY


def _vps_resolved_ssh_target(state):
    ssh_t = str(state.get("sshTarget") or "").strip()
    ip = str(state.get("serverIp") or "").strip()
    if ssh_t:
        host_only = ssh_t.split("@", 1)[-1]
        is_bare_alias = ("@" not in ssh_t) and ("." not in host_only) and (":" not in host_only)
        if is_bare_alias and ip and not _has_defined_ssh_host_alias(ssh_t):
            return f"root@{ip}"
        return ssh_t
    return f"root@{ip}" if ip else ""


def _vps_server_key_hash(state):
    t = _vps_resolved_ssh_target(state).lower()
    if not t:
        return ""
    return hashlib.sha256(t.encode("utf-8")).hexdigest()[:24]


def _save_vps_health_snapshot(state, snap_obj):
    kh = _vps_server_key_hash(state)
    if not kh:
        return None
    hp = SUPPORT_DIR / "vps_health.json"
    prev = {}
    if hp.exists():
        try:
            prev = json.loads(hp.read_text(encoding="utf-8"))
            if prev.get("serverKeyHash") != kh:
                prev = {}
        except Exception:
            prev = {}
    now_f = float(time.time())
    persisted = {
        "serverKeyHash": kh,
        "fetchedAt": now_f,
        "osPrettyName": str(snap_obj.get("osPrettyName") or prev.get("osPrettyName") or "Ubuntu / Debian"),
        "cpuCores": int(snap_obj.get("cpuCores") or 1),
        "load1": float(snap_obj.get("load1") or 0.0),
        "load5": float(snap_obj.get("load5") or 0.0),
        "load15": float(snap_obj.get("load15") or 0.0),
        "memTotalMb": int(snap_obj.get("memTotalMb") or 0),
        "memUsedPct": int(snap_obj.get("memUsedPct") or 0),
        "swapUsedPct": int(snap_obj.get("swapUsedPct") or 0),
        "diskTotalGb": float(snap_obj.get("diskTotalGb") or 0.0),
        "diskFreeGb": float(snap_obj.get("diskFreeGb") or 0.0),
        "diskUsedPct": int(snap_obj.get("diskUsedPct") or 0),
        "uptimeSeconds": int(snap_obj.get("uptimeSeconds") or prev.get("uptimeSeconds") or 0),
        "rebootRequired": bool(snap_obj.get("rebootRequired", False)),
        "aptUpgradable": int(snap_obj.get("aptUpgradable") or 0),
        "aptSecurity": int(snap_obj.get("aptSecurity") or 0),
        "svcXuiActive": bool(snap_obj.get("svcXuiActive", True)),
        "svcCaddyActive": bool(snap_obj.get("svcCaddyActive", True)),
        "svcHy2Active": bool(snap_obj.get("svcHy2Active", True)),
        "svcSubgenActive": bool(snap_obj.get("svcSubgenActive", True)),
        "subgenFailed": bool(snap_obj.get("subgenFailed", False)),
        "subgenUsingCache": bool(snap_obj.get("subgenUsingCache", False)),
        "subgenStale": bool(snap_obj.get("subgenStale", False)),
        "missingRemoteProfiles": bool(snap_obj.get("missingRemoteProfiles", False)),
        "xuiVersion": str(snap_obj.get("xuiVersion") or prev.get("xuiVersion") or ""),
        "xuiLatestVersion": str(snap_obj.get("xuiLatestVersion") or prev.get("xuiLatestVersion") or ""),
        "hy2Version": str(snap_obj.get("hy2Version") or prev.get("hy2Version") or ""),
        "hy2LatestVersion": str(snap_obj.get("hy2LatestVersion") or prev.get("hy2LatestVersion") or ""),
        "caddyVersion": str(snap_obj.get("caddyVersion") or prev.get("caddyVersion") or ""),
        "servicesAutoHealed": list(snap_obj.get("servicesAutoHealed") or []),
    }
    if snap_obj.get("sniCertDays") is not None:
        persisted["sniCertDays"] = int(snap_obj["sniCertDays"])
    if int(snap_obj.get("subgenUpdatedAt") or 0) > 0:
        persisted["subgenUpdatedAt"] = int(snap_obj["subgenUpdatedAt"])
    elif int(prev.get("subgenUpdatedAt") or 0) > 0:
        persisted["subgenUpdatedAt"] = int(prev["subgenUpdatedAt"])
    try:
        _atomic_write_json(hp, persisted, indent=2, sort_keys=False, mode=0o600)
    except Exception:
        pass
    return persisted


def _is_foreign_or_missing_sni(raw_sni, server_ip):
    sni = str(raw_sni or "").strip().lower()
    ip = str(server_ip or "").strip().lower()
    if not sni or sni == ip:
        return True
    foreign = (
        "microsoft.com", "apple.com", "icloud.com", "cloudflare.com",
        "yahoo.com", "google.com", "gstatic.com", "amazon.com", "amazonaws.com",
        "mozilla.org", "amd.com",
    )
    return any(sni == d or sni.endswith("." + d) for d in foreign)


def _push_subgen_state_to_vps(state, rt=None):
    if rt is None:
        rt = load_runtime_secrets()
    ssh_target = _vps_resolved_ssh_target(state)
    if not ssh_target or not str(state.get("serverIp") or "").strip():
        return False, tr("VPS не настроен.", "No VPS configured.")
    ssh_key = str(state.get("sshKeyPath") or "").strip()

    sub_p = resolve_subgen_script()
    rules_p = resolve_rules_sync_script()
    if not rules_p.exists() and REPO_DIR and (REPO_DIR / "cli/rules_sync.py").exists():
        rules_p = REPO_DIR / "cli/rules_sync.py"
    sys_p = resolve_sysctl_conf()

    subgen_scr = sub_p.read_text(encoding="utf-8", errors="ignore") if sub_p.exists() else ""
    rules_scr = rules_p.read_text(encoding="utf-8", errors="ignore") if rules_p.exists() else ""
    sysctl_conf = sys_p.read_text(encoding="utf-8", errors="ignore") if sys_p.exists() else ""
    if not subgen_scr:
        return False, tr("Скрипт shytokryto-subgen.py не найден.", "shytokryto-subgen.py not found.")

    cache_file = SUPPORT_DIR / "provider_cache.json"
    seed_raw = cache_file.read_text(encoding="utf-8", errors="ignore") if cache_file.exists() else ""
    per_sub_caches = {}
    for pc in SUPPORT_DIR.glob("provider_cache_*.json"):
        if pc.is_file():
            raw = pc.read_text(encoding="utf-8", errors="ignore")
            if raw:
                per_sub_caches[pc.name] = raw
    compiled_srs_b64 = {}
    rules_dir = SUPPORT_DIR / "rules"
    if rules_dir.is_dir():
        for pat in ("*.srs", "*.mrs"):
            for rf in rules_dir.glob(pat):
                if rf.is_file():
                    raw_b = rf.read_bytes()
                    if raw_b:
                        compiled_srs_b64[rf.name] = base64.b64encode(raw_b).decode("ascii")

    sub_map = rt.get("subUrlsById") if isinstance(rt.get("subUrlsById"), dict) else {}
    raw_subs = state.get("subscriptions") if isinstance(state.get("subscriptions"), list) else []
    subs_payload = []
    for s in raw_subs:
        if not isinstance(s, dict):
            continue
        sid = str(s.get("id") or "").strip()
        u = str(sub_map.get(sid) or s.get("url") or "").strip()
        if not u and len(raw_subs) == 1:
            u = str(rt.get("vpnSubUrl") or state.get("vpnSubUrl") or "").strip()
        item = dict(s)
        if u:
            item["url"] = u
        subs_payload.append(item)

    def _prof_has_vpn(pr_obj):
        en_ids = [str(x).strip() for x in (pr_obj.get("enabledSubscriptionIds") or []) if str(x).strip()]
        cands = [s for s in subs_payload if s.get("enabled", True) is not False and (not en_ids or str(s.get("id") or "").strip() in en_ids)]
        if any(str(s.get("url") or "").strip().startswith(("http://", "https://")) for s in cands):
            return True
        if not subs_payload:
            leg = str(rt.get("vpnSubUrl") or state.get("vpnSubUrl") or "").strip()
            return leg.startswith(("http://", "https://"))
        return False

    has_vps_cfg = bool(str(state.get("serverIp") or "").strip() and str(rt.get("uuid") or "").strip() and str(rt.get("publicKey") or "").strip())

    def _eff_mode(pr_obj):
        m = str(pr_obj.get("routingMode") or "dual").strip()
        if m not in ("dual", "vps_only", "vpn_only"):
            m = "dual"
        hv = _prof_has_vpn(pr_obj)
        if not hv and has_vps_cfg:
            return "vps_only"
        if hv and not has_vps_cfg:
            return "vpn_only"
        return m

    tok_map = dict(rt.get("remoteSubTokensByProfileId")) if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
    rt_tok_dirty = False
    sync_profiles = []
    tokens = []
    for pr in (state.get("profiles") or []):
        if not isinstance(pr, dict):
            continue
        eff = _eff_mode(pr)
        if eff == "vpn_only" and not _prof_has_vpn(pr):
            continue
        pid = str(pr.get("id") or "").strip()
        tok = str(tok_map.get(pid) or pr.get("remoteSubToken") or "").strip()
        if not tok and pid:
            tok = secrets.token_hex(32)
            tok_map[pid] = tok
            rt_tok_dirty = True
        if not tok:
            continue
        sync_profiles.append({
            "id": pid,
            "name": str(pr.get("name") or "Основной"),
            "remoteSubToken": tok,
            "routingMode": eff,
            "enabledSubscriptionIds": [str(x) for x in (pr.get("enabledSubscriptionIds") or [])],
            "enabledDirections": [str(x) for x in (pr.get("enabledDirections") or [])],
            "forbidDirectByDirection": pr.get("forbidDirectByDirection") or {},
            "autoFallback": bool(pr.get("autoFallback", True)),
            "vpnFallbackToVps": bool(pr.get("vpnFallbackToVps", True)),
            "strictVpsIpLock": bool(pr.get("strictVpsIpLock", True)),
            "lanBypass": bool(pr.get("lanBypass", True)),
            "defaults": pr.get("defaults") or dict(DEFAULT_ROUTES),
            "games": pr.get("games") or [],
            "rules": pr.get("rules") or [],
        })
        tokens.append(tok)
    if rt_tok_dirty:
        rt["remoteSubTokensByProfileId"] = tok_map
        save_runtime_secrets(rt)
        _sync_vault_from_runtime()

    prof = get_active_profile(state)
    act_mode = _eff_mode(prof)
    leg_tok = _extract_sub_token_from_url(rt.get("remoteSingBoxUrl") or "")
    if act_mode != "vpn_only" and leg_tok and leg_tok not in tokens:
        tokens.append(leg_tok)

    payload = {
        "clientInstanceId": get_client_instance_id(),
        "serverIp": str(state.get("serverIp") or rt.get("serverIp") or ""),
        "visionPort": str(state.get("visionPort") or "443"),
        "xhttpPort": str(state.get("xhttpPort") or "8443"),
        "xhttpPath": str(state.get("xhttpPath") or "/api/v2/stream"),
        "fingerprint": str(state.get("fingerprint") or "chrome"),
        "serverName": str(state.get("serverName") or ""),
        "savedCustomSniDomain": str(state.get("savedCustomSniDomain") or ""),
        "uuid": str(rt.get("uuid") or state.get("uuid") or ""),
        "publicKey": str(rt.get("publicKey") or state.get("publicKey") or ""),
        "shortId": str(rt.get("shortId") or state.get("shortId") or ""),
        "hy2Password": str(rt.get("hy2Password") or state.get("hy2Password") or ""),
        "vpnSubUrl": str(rt.get("vpnSubUrl") or state.get("vpnSubUrl") or ""),
        "subscriptions": subs_payload,
        "subUrlsById": {str(s["id"]): str(s["url"]) for s in subs_payload if str(s.get("id") or "").strip() and str(s.get("url") or "").strip()},
        "routingMode": act_mode,
        "lanBypass": bool(prof.get("lanBypass", True)),
        "vpsCountryCode": str(state.get("vpsCountryCode") or "DE").upper(),
        "secondaryCountryCode": resolve_secondary_country(state),
        "enabledDirections": resolve_enabled_directions(state),
        "forbidDirectByDirection": prof.get("forbidDirectByDirection") or {},
        "defaults": prof.get("defaults") or dict(DEFAULT_ROUTES),
        "games": prof.get("games") or [],
        "rules": prof.get("rules") or [],
        "profiles": sync_profiles,
        "activeTokens": sorted(set(tokens)),
        "activeProfileId": str(prof.get("id") or ""),
        "subgenScript": subgen_scr,
        "rulesSyncScript": rules_scr,
        "sysctlConf": sysctl_conf,
        "seedNodesRaw": seed_raw,
        "perSubCaches": per_sub_caches,
        "compiledSrsBase64": compiled_srs_b64,
        "selfSniEnabled": bool(state.get("selfSniEnabled", True)),
        "foreignSniDomain": str(rt.get("foreignSniDomain") or state.get("foreignSniDomain") or ""),
        "sniFallbackEnabled": bool(state.get("sniFallbackEnabled", False)),
        "sniFallbackDomain": str(state.get("sniFallbackDomain") or rt.get("sniFallbackDomain") or ""),
        "fallbackVisionPort": str(state.get("fallbackVisionPort") or rt.get("fallbackVisionPort") or "8444"),
    }

    remote_py = VPS_PUSH_REMOTE_PY
    b64 = base64.b64encode(remote_py.encode("utf-8")).decode("ascii")
    res = _run_ssh_command(
        ssh_target,
        f"/usr/bin/python3 -c \"import base64; exec(base64.b64decode('{b64}').decode())\"",
        ssh_key=ssh_key,
        input_data=json.dumps(payload, ensure_ascii=False),
        timeout=65,
    )
    if res.returncode != 0:
        err_s = (res.stderr or res.stdout or f"exit {res.returncode}").strip()
        return False, f"SSH ({ssh_target}): {err_s}"
    return True, f"VPS remote profiles synced ({len(sync_profiles)})"


def _confirm_destructive_cli(prompt_text, yes=False):
    if yes:
        return True
    if not sys.stdin.isatty():
        return False
    try:
        ans = input(f"{prompt_text} [y/N]: ").strip().lower()
        return ans in ("y", "yes", "д", "да")
    except (EOFError, KeyboardInterrupt):
        return False


def _remove_managed_ssh_aliases():
    if _IS_SANDBOXED:
        return
    ssh_dir = _REAL_HOME / ".ssh"
    cfg_p = ssh_dir / "config"
    bak_p = ssh_dir / "config.shytokryto.bak"
    if cfg_p.exists():
        try:
            lines = cfg_p.read_text(encoding="utf-8", errors="ignore").splitlines()
            out = []
            skip_managed = False
            skip_body = False
            for ln in lines:
                trimmed = ln.strip()
                if trimmed == "# shytokryto managed VPS alias":
                    skip_managed = True
                    skip_body = False
                    continue
                if skip_managed:
                    if trimmed.lower().startswith("host "):
                        skip_managed = False
                        skip_body = True
                        continue
                    if not trimmed:
                        continue
                    skip_managed = False
                if skip_body:
                    if ln.startswith((" ", "\t")) or not trimmed:
                        continue
                    skip_body = False
                out.append(ln)
            cleaned = "\n".join(out).strip("\n")
            if not cleaned:
                cfg_p.unlink(missing_ok=True)
            else:
                cfg_p.write_text(cleaned + "\n", encoding="utf-8")
                cfg_p.chmod(0o600)
        except Exception:
            pass
    try:
        bak_p.unlink(missing_ok=True)
    except Exception:
        pass


def _remove_software_update_locks():
    if _IS_SANDBOXED:
        return
    brew_bin = shutil.which("brew") or next((p for p in ("/opt/homebrew/bin/brew", "/usr/local/bin/brew") if os.path.exists(p)), None)
    if brew_bin:
        env = dict(os.environ, HOMEBREW_FORBIDDEN_FORMULAE="", HOMEBREW_FORBIDDEN_CASKS="")
        subprocess.run([brew_bin, "unpin", "sing-box", "mihomo"], env=env, capture_output=True)
    zshrc = _REAL_HOME / ".zshrc"
    if zshrc.exists():
        try:
            lines = zshrc.read_text(encoding="utf-8", errors="ignore").splitlines()
            out = []
            skip_block = False
            for ln in lines:
                s = ln.strip()
                if s in ("# === SHYTOKRYTO ALIASES ===", "# === CLASH-MI-ER ALIASES ==="):
                    skip_block = True
                    continue
                if skip_block:
                    if s in ("# === END SHYTOKRYTO ALIASES ===", "# === END CLASH-MI-ER ALIASES ==="):
                        skip_block = False
                    continue
                if s in (
                    "# === SHYTOKRYTO HOMEBREW LOCK ===",
                    'export HOMEBREW_FORBIDDEN_CASKS="lulu"',
                    'export HOMEBREW_FORBIDDEN_FORMULAE="sing-box mihomo"',
                ):
                    continue
                out.append(ln)
            cleaned = "\n".join(out).strip("\n")
            zshrc.write_text((cleaned + "\n") if cleaned else "", encoding="utf-8")
        except Exception:
            pass
    try:
        (_REAL_HOME / ".zshrc.shytokryto.bak").unlink(missing_ok=True)
    except Exception:
        pass


def _revert_browser_policies_and_extensions():
    if _IS_SANDBOXED:
        return
    ext_ids = (
        EXT_TIMEZONE,
        "bnomihigiccainjcjblhencggcphffld",
        EXT_UBLOCK_LITE,
        EXT_WEBRTC,
    )
    supp_dirs = set()
    browsers = _detect_installed_browsers(home_dir=_REAL_HOME)
    for br in browsers:
        bid = str(br.get("id") or "").strip()
        eng = str(br.get("engine") or "")
        sp = str(br.get("support_path") or "").strip()
        if sp:
            supp_dirs.add(pathlib.Path(sp))
        if not bid or bid == "com.apple.Safari":
            continue
        if eng == "Gecko":
            gp = _REAL_HOME / "Library/Preferences" / f"{bid}.plist"
            if gp.exists():
                try:
                    with open(gp, "rb") as fh:
                        d = plistlib.load(fh)
                    for k in ("EnterprisePoliciesEnabled", "DNSOverHTTPS", "Permissions", "Preferences", "ExtensionSettings"):
                        d.pop(k, None)
                    if d:
                        with open(gp, "wb") as f:
                            plistlib.dump(d, f)
                    else:
                        gp.unlink(missing_ok=True)
                except Exception:
                    pass
        elif eng == "Chromium" and shutil.which("defaults"):
            for k in ("DnsOverHttpsMode", "DefaultGeolocationSetting", "BlockThirdPartyCookies", "WebRtcIPHandling", "QuicAllowed"):
                subprocess.run(["defaults", "delete", bid, k], capture_output=True)

    supp_root = _REAL_HOME / "Library/Application Support"
    for rel in (
        "Google/Chrome",
        "Google/Chrome Beta",
        "Google/Chrome Canary",
        "BraveSoftware/Brave-Browser",
        "BraveSoftware/Brave-Browser-Beta",
        "BraveSoftware/Brave-Browser-Nightly",
        "Microsoft Edge",
        "Vivaldi",
        "Chromium",
        "Arc/User Data",
        "Dia/User Data",
        "Comet",
        "com.operasoftware.Opera",
    ):
        supp_dirs.add(supp_root / rel)
    for base_d in supp_dirs:
        ext_dir = base_d / "External Extensions"
        if ext_dir.is_dir():
            for eid in ext_ids:
                try:
                    (ext_dir / f"{eid}.json").unlink(missing_ok=True)
                except Exception:
                    pass


def _fetch_vps_server_export(ssh_target, ssh_key="", timeout=25):
    remote_py = (
        "import json,os,sqlite3; "
        "p='/root/shytokryto-server-export.json'; "
        "d=json.load(open(p,encoding='utf-8')) if os.path.exists(p) else {}; "
        "db='/etc/x-ui/x-ui.db'; "
        "\ntry:\n"
        " if os.path.exists(db):\n"
        "  con=sqlite3.connect(db); cur=con.cursor(); "
        "  rows=cur.execute(\"SELECT port,remark,stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC\").fetchall(); "
        "  con.close(); "
        "  seen_prim=None; fb_hint=int(str(d.get('fallbackVisionPort') or '8444').strip() or '8444'); fb_found=False; "
        "\n  for port,remark,st_raw in rows:\n"
        "   st=json.loads(st_raw or '{}'); net=str(st.get('network') or 'tcp').lower(); "
        "   rs=st.get('realitySettings') or {}; snames=rs.get('serverNames') or []; p_num=int(port); "
        "   is_fb=(str(remark or '').strip()=='shytokryto-fallback-vision') or (net not in ('xhttp','splithttp') and ((seen_prim is not None and p_num!=seen_prim) or (p_num==fb_hint and p_num!=443))); "
        "\n   if is_fb:\n"
        "    fb_found=True; d['sniFallbackEnabled']=True; d['fallbackVisionPort']=str(port); "
        "\n    if snames:\n     d['sniFallbackDomain']=str(snames[0]);\n"
        "\n   elif net not in ('xhttp','splithttp') and seen_prim is None:\n"
        "    seen_prim=p_num;\n"
        "\n  if rows and not fb_found:\n"
        "   d['sniFallbackEnabled']=False;\n"
        "except Exception:\n pass\n"
        "print(json.dumps(d))"
    )
    b64 = base64.b64encode(remote_py.encode("utf-8")).decode("ascii")
    return _run_ssh_command(
        ssh_target,
        f"echo '{b64}' | base64 -d | python3",
        ssh_key=ssh_key,
        timeout=timeout,
    )


def _remove_this_mac_profiles_from_vps(state, timeout=8):
    if _IS_SANDBOXED:
        return True
    ssh_target = _vps_resolved_ssh_target(state)
    if not str(state.get("serverIp") or "").strip() or not ssh_target:
        return True
    profs = state.get("profiles") or []
    rt = load_runtime_secrets()
    tok_map = rt.get("remoteSubTokensByProfileId") if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
    local_tokens = []
    for p in profs:
        if not isinstance(p, dict):
            continue
        pid = str(p.get("id") or "").strip()
        tok = str(tok_map.get(pid) or p.get("remoteSubToken") or "").strip()
        if tok:
            local_tokens.append(tok)
    payload = {
        "clientInstanceId": get_client_instance_id(),
        "profileIds": [str(p.get("id") or "").strip() for p in profs if isinstance(p, dict) and p.get("id")],
        "localTokens": local_tokens,
    }
    remote_py = """
import glob, json, os, shutil, sys
d = json.loads(sys.stdin.read() or "{}")
cid = "".join(c for c in str(d.get("clientInstanceId") or "").lower() if c.isalnum() or c in "_-")
pids_low = set(str(x).strip().lower() for x in (d.get("profileIds") or []) if str(x).strip())
local_toks = set(str(x).strip() for x in (d.get("localTokens") or []) if str(x).strip())
prof_dir = "/etc/shytokryto/profiles"
www_root = "/var/www/shytokryto"
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        bn = os.path.basename(pf)
        if (cid and bn.startswith(f"{cid}__")) or ("__" not in bn and bn[:-5].lower() in pids_low):
            try: os.unlink(pf)
            except Exception: pass
surviving = set()
for jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
    if not os.path.exists(jp):
        continue
    try:
        j_obj = json.load(open(jp, encoding="utf-8"))
        if not isinstance(j_obj, dict):
            continue
        t = str(j_obj.get("subToken") or j_obj.get("remoteSubToken") or "").strip()
        if t and t in local_toks:
            for k in ("subToken", "remoteSubToken", "outputPath", "outputMihomoPath", "remoteSingBoxUrl"):
                j_obj.pop(k, None)
            open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(j_obj, indent=2, ensure_ascii=False) + "\\n")
            os.chmod(jp + ".tmp", 0o600)
            os.replace(jp + ".tmp", jp)
        elif t and jp.endswith("subgen.json"):
            surviving.add(t)
    except Exception:
        pass
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        try:
            t = str(json.load(open(pf, encoding="utf-8")).get("subToken") or "").strip()
            if t: surviving.add(t)
        except Exception:
            pass
if os.path.isdir(www_root):
    for tok in (local_toks - surviving):
        sd = os.path.join(www_root, f"sub-{tok}")
        if os.path.isdir(sd):
            shutil.rmtree(sd, ignore_errors=True)
"""
    b64 = base64.b64encode(remote_py.encode("utf-8")).decode("ascii")
    r = _run_ssh_command(
        ssh_target,
        f"/usr/bin/python3 -c \"import base64; exec(base64.b64decode('{b64}').decode())\"",
        ssh_key=str(state.get("sshKeyPath") or "").strip(),
        input_data=json.dumps(payload),
        timeout=timeout + 4,
        connect_timeout=int(timeout),
    )
    return r.returncode == 0


def cmd_vps(args):
    state = load_config_state()
    rt = load_runtime_secrets()
    state.pop("vpsProfiles", None)
    state.pop("activeVpsId", None)

    vcmd = args.vps_cmd or "status"
    if vcmd == "status":
        uuid_v = str(rt.get("uuid") or state.get("uuid") or "").strip()
        pub_v = str(rt.get("publicKey") or state.get("publicKey") or "").strip()
        hy2_v = str(rt.get("hy2Password") or state.get("hy2Password") or "").strip()
        configured = bool(state.get("serverIp") and uuid_v and pub_v)
        last_chk = 0
        sub_upd = 0
        has_upd = False
        hp = SUPPORT_DIR / "vps_health.json"
        if configured and hp.exists():
            try:
                hd = json.loads(hp.read_text(encoding="utf-8"))
                if hd.get("serverKeyHash") == _vps_server_key_hash(state):
                    last_chk = int(float(hd.get("fetchedAt") or 0))
                    sub_upd = int(hd.get("subgenUpdatedAt") or 0)
                    x_upd = bool(hd.get("xuiVersion") and hd.get("xuiLatestVersion") and _parse_ver_tuple(hd["xuiLatestVersion"]) > _parse_ver_tuple(hd["xuiVersion"]))
                    h_upd = bool(hd.get("hy2Version") and hd.get("hy2LatestVersion") and _parse_ver_tuple(hd["hy2LatestVersion"]) > _parse_ver_tuple(hd["hy2Version"]))
                    has_upd = int(hd.get("aptUpgradable") or 0) > 0 or x_upd or h_upd
            except Exception:
                pass
        info = {
            "configured": configured,
            "country": str(state.get("vpsCountryCode") or "DE").upper(),
            "sshTarget": str(state.get("sshTarget") or ""),
            "visionPort": str(state.get("visionPort") or "443"),
            "xhttpPort": str(state.get("xhttpPort") or "8443"),
            "hasHysteria2": bool(hy2_v),
            "lastCheckedAt": last_chk,
            "lastCheckedFormatted": _fmt_ts(last_chk),
            "subgenUpdatedAt": sub_upd,
            "subgenUpdatedFormatted": _fmt_ts(sub_upd),
            "hasPendingUpdates": has_upd,
        }
        if getattr(args, "json", False):
            print(json.dumps(info, ensure_ascii=False, indent=2))
        elif not configured:
            print(tr("VPS не подключён. Подключи через: shytokryto vps set <ssh-адрес>", "VPS not configured. Connect via: shytokryto vps set <ssh-host>"))
        else:
            chk_s = f", {tr('проверено', 'checked')}: {info['lastCheckedFormatted']}" if info["lastCheckedFormatted"] else ""
            print(f"[OK] VPS {info['country']} (ssh: {info['sshTarget'] or '—'}, Vision: {info['visionPort']}/tcp, XHTTP: {info['xhttpPort']}/tcp{chk_s})")
        return 0

    if vcmd in ("set", "add", "sync", "clear"):
        _ensure_v2_state(state, rt)

    if vcmd == "check":
        ssh_target = _vps_resolved_ssh_target(state)
        if not ssh_target:
            print(f"{err_tag()} {tr('VPS не настроен.', 'No VPS configured.')}", file=sys.stderr)
            return 1
        ssh_key = str(state.get("sshKeyPath") or "").strip()
        py_code = "import json\nres = {}\n" + _VPS_TELEMETRY_PY + "\n_collect_telemetry(res)\nprint(json.dumps(res))\n"
        b64 = base64.b64encode(py_code.encode("utf-8")).decode("ascii")
        res = _run_ssh_command(ssh_target, f"echo '{b64}' | base64 -d | python3", ssh_key=ssh_key, timeout=25)
        if res.returncode != 0 or "{" not in (res.stdout or ""):
            print(f"{err_tag()} SSH ({ssh_target}): {(res.stderr or 'check failed').strip()}", file=sys.stderr)
            return 1
        snap = json.loads(res.stdout[res.stdout.index("{"):])
        persisted = _save_vps_health_snapshot(state, snap)
        post_app_notification()
        checked_at = int(persisted["fetchedAt"])
        out_payload = dict(persisted)
        out_payload["checkedFormatted"] = _fmt_ts(checked_at)
        out_payload["subgenUpdatedFormatted"] = _fmt_ts(persisted.get("subgenUpdatedAt", 0))
        if getattr(args, "json", False):
            print(json.dumps(out_payload, ensure_ascii=False, indent=2))
            return 0
        cpu_pct = int(round((persisted["load1"] / max(1, persisted["cpuCores"])) * 100.0))
        print(f"[OK] VPS ({state.get('vpsCountryCode') or 'DE'}) — {persisted['osPrettyName']} | {tr('проверено', 'checked')}: {_fmt_ts(checked_at)}")
        print(f"  CPU: {cpu_pct}% ({persisted['cpuCores']} vCPU) | RAM: {persisted['memUsedPct']}% | Disk: {persisted['diskUsedPct']}% ({persisted['diskFreeGb']} GB free)")
        print(f"  apt: +{persisted['aptUpgradable']} (sec: {persisted['aptSecurity']}) | 3x-ui: {persisted['xuiVersion']}->{persisted['xuiLatestVersion'] or '—'} | Hy2: {persisted['hy2Version']}->{persisted['hy2LatestVersion'] or '—'}")
        if out_payload["subgenUpdatedFormatted"]:
            print(f"  subgen QR: {out_payload['subgenUpdatedFormatted']}")
        return 0

    if vcmd in ("update", "clean-logs"):
        ssh_target = _vps_resolved_ssh_target(state)
        if not ssh_target:
            print(f"{err_tag()} {tr('VPS не настроен.', 'No VPS configured.')}", file=sys.stderr)
            return 1
        clean_only = (vcmd == "clean-logs") or bool(getattr(args, "clean_only", False))
        uses_custom_sni = bool(state.get("selfSniEnabled", True)) and (not _is_foreign_or_missing_sni(state.get("serverName"), state.get("serverIp")))
        ssh_key = str(state.get("sshKeyPath") or "").strip()
        upd_py = f"""
import datetime, glob, json, os, platform, re, shutil, subprocess, tarfile, tempfile, time, urllib.parse, urllib.request
clean_only = { "True" if clean_only else "False" }
uses_custom_sni = { "True" if uses_custom_sni else "False" }
res = {{"updatedItems": "", "alreadyUpToDate": False}}
updated_items = []
env = dict(os.environ, DEBIAN_FRONTEND="noninteractive")
mach = platform.machine().lower()
arch = "arm64" if mach in ("aarch64", "arm64") else "amd64"

def parse_ver(s):
    m = re.search(r"(\\d+\\.\\d+(?:\\.\\d+)?)", s or "")
    return [int(x) for x in m.group(1).split(".")] if m else []

def is_newer(inst_s, lat_s):
    a, b = parse_ver(inst_s), parse_ver(lat_s)
    if not a or not b:
        return False
    for i in range(max(len(a), len(b))):
        av = a[i] if i < len(a) else 0
        bv = b[i] if i < len(b) else 0
        if bv != av:
            return bv > av
    return False

def gh_release(repo):
    rq = urllib.request.Request(f"https://api.github.com/repos/{{repo}}/releases/latest", headers={{"User-Agent": "shytokryto/{CLI_VERSION}"}})
    with urllib.request.urlopen(rq, timeout=6.0) as rp:
        return json.loads(rp.read().decode("utf-8", errors="ignore"))

def svc_active(n):
    try:
        return subprocess.run(["systemctl", "is-active", n], text=True, capture_output=True, timeout=3).stdout.strip() == "active"
    except Exception:
        return False

def _download_fast(url, dst):
    import concurrent.futures
    ua = "shytokryto/{CLI_VERSION}"
    final_url = url
    cl = 0
    ar = ""
    try:
        hrq = urllib.request.Request(url, method="HEAD", headers={{"User-Agent": ua}})
        with urllib.request.urlopen(hrq, timeout=12) as hrp:
            final_url = hrp.geturl() or url
            cl = int(hrp.headers.get("Content-Length") or 0)
            ar = str(hrp.headers.get("Accept-Ranges") or "").lower()
    except Exception:
        pass
    if cl >= 2 * 1024 * 1024 and "bytes" in ar:
        chunk_sz = 2 * 1024 * 1024
        ranges = [(s, min(cl - 1, s + chunk_sz - 1)) for s in range(0, cl, chunk_sz)]
        with open(dst, "wb") as fp_pre:
            fp_pre.truncate(cl)
        fd = os.open(dst, os.O_RDWR)
        try:
            def _fetch_chunk(span):
                s, e = span
                last_err = None
                for _attempt in range(3):
                    try:
                        crq = urllib.request.Request(final_url, headers={{"User-Agent": ua, "Range": f"bytes={{s}}-{{e}}"}})
                        with urllib.request.urlopen(crq, timeout=60) as crp:
                            data = crp.read()
                        if len(data) != (e - s + 1):
                            raise RuntimeError(f"Short chunk {{len(data)}} vs {{e - s + 1}}")
                        os.pwrite(fd, data, s)
                        return len(data)
                    except Exception as exc:
                        last_err = exc
                raise last_err
            with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
                total = sum(pool.map(_fetch_chunk, ranges))
            if total == cl:
                return
        except Exception:
            pass
        finally:
            try:
                os.close(fd)
            except Exception:
                pass
    try:
        os.unlink(dst)
    except Exception:
        pass
    frq = urllib.request.Request(url, headers={{"User-Agent": ua}})
    with urllib.request.urlopen(frq, timeout=180) as frp, open(dst, "wb") as out_fp:
        shutil.copyfileobj(frp, out_fp)

apt_cnt = 0
xui_tag, xui_need = "", False
hy_tag, hy_need = "", False
skip_full = False

if not clean_only:
    if shutil.which("apt-get"):
        subprocess.run(["apt-get", "update", "-o", "DPkg::Lock::Timeout=120", "-y"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
        pre = subprocess.run(["apt-get", "-s", "-o", "Debug::NoLocking=true", "upgrade"], text=True, capture_output=True, timeout=10).stdout
        apt_cnt = sum(1 for ln in pre.splitlines() if ln.startswith("Inst "))
    if os.path.exists("/usr/local/x-ui/x-ui"):
        try:
            cur_x = subprocess.run(["/usr/local/x-ui/x-ui", "-v"], text=True, capture_output=True, timeout=4).stdout.strip()
            xui_tag = str(gh_release("MHSanaei/3x-ui").get("tag_name") or "").strip()
            xui_need = bool(xui_tag and is_newer(cur_x, xui_tag))
        except Exception:
            pass
    if os.path.exists("/usr/local/bin/hysteria"):
        try:
            cur_h = subprocess.run(["/usr/local/bin/hysteria", "version"], text=True, capture_output=True, timeout=4).stdout
            hy_tag = str(gh_release("apernet/hysteria").get("tag_name") or "").strip()
            hy_need = bool(hy_tag and is_newer(cur_h, hy_tag))
        except Exception:
            pass
    svcs_ok = svc_active("x-ui")
    if uses_custom_sni:
        if os.path.exists("/etc/caddy/Caddyfile") and not svc_active("caddy"):
            svcs_ok = False
        if os.path.exists("/etc/hysteria/config.yaml") and not svc_active("hysteria-server"):
            svcs_ok = False
        if os.path.exists("/etc/systemd/system/shytokryto-subgen.timer") and not svc_active("shytokryto-subgen.timer"):
            svcs_ok = False
        if svcs_ok and os.path.exists("/etc/systemd/system/shytokryto-subgen.service"):
            sub_ts_chk = 0
            ps_chk = "/etc/shytokryto/provider_status.json"
            if os.path.exists(ps_chk):
                try:
                    ps_obj = json.load(open(ps_chk, encoding="utf-8"))
                    sub_ts_chk = max(
                        sub_ts_chk,
                        int(ps_obj.get("lastLiveSuccessAt") or 0),
                        int(ps_obj.get("updatedAt") or 0),
                        int(os.path.getmtime(ps_chk)),
                    )
                except Exception:
                    pass
            for _prop in ("ExecMainExitTimestampRealtime", "ExecMainExitTimestamp", "StateChangeTimestamp"):
                try:
                    raw_t = subprocess.run(["systemctl", "show", "-p", _prop, "--value", "shytokryto-subgen.service"], text=True, capture_output=True, timeout=3).stdout.strip()
                    if raw_t and raw_t not in ("0", "n/a"):
                        if raw_t.isdigit():
                            v_t = int(raw_t)
                            sub_ts_chk = max(sub_ts_chk, v_t // 1_000_000 if v_t > 10_000_000_000 else v_t)
                        else:
                            ep_t = subprocess.run(["date", "-d", raw_t, "+%s"], text=True, capture_output=True, timeout=2).stdout.strip()
                            if ep_t.isdigit():
                                sub_ts_chk = max(sub_ts_chk, int(ep_t))
                except Exception:
                    pass
            for _p in glob.glob("/var/www/shytokryto/sub-*/sing-box.json"):
                try:
                    sub_ts_chk = max(sub_ts_chk, int(os.path.getmtime(_p)))
                except Exception:
                    pass
            if sub_ts_chk <= 0 or int(time.time() - sub_ts_chk) > 10800:
                svcs_ok = False
    if apt_cnt == 0 and (not xui_need) and (not hy_need) and svcs_ok:
        res["alreadyUpToDate"] = True
        skip_full = True

if not skip_full:
    if not clean_only:
        bk_root = "/root/shytokryto-backups"
        os.makedirs(bk_root, exist_ok=True)
        ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d-%H%M%S")
        bk_dir = os.path.join(bk_root, ts)
        os.makedirs(bk_dir, exist_ok=True)
        for src in ("/etc/x-ui/x-ui.db", "/etc/caddy/Caddyfile", "/etc/hysteria/config.yaml", "/root/shytokryto-server-export.json"):
            if os.path.exists(src):
                shutil.copy2(src, os.path.join(bk_dir, os.path.basename(src)))
        snaps = sorted([d for d in os.listdir(bk_root) if os.path.isdir(os.path.join(bk_root, d))])
        for old_d in snaps[:-3]:
            shutil.rmtree(os.path.join(bk_root, old_d), ignore_errors=True)
    if clean_only:
        subprocess.run(["journalctl", "--rotate"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["journalctl", "--vacuum-time=1s"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for pat in (
            "/var/log/caddy/*.log", "/var/log/xray/*.log", "/var/log/x-ui*.log", "/usr/local/x-ui/*.log",
            "/var/log/syslog", "/var/log/auth.log", "/var/log/kern.log", "/var/log/ufw.log",
            "/var/log/btmp", "/var/log/wtmp", "/var/log/lastlog", "/var/log/dpkg.log",
            "/var/log/apt/*.log", "/var/log/fail2ban.log", "/var/log/unattended-upgrades/*.log",
        ):
            for fp in glob.glob(pat):
                if os.path.isfile(fp) and not os.path.islink(fp):
                    try:
                        open(fp, "wb").close()
                    except Exception:
                        pass
        for pat in (
            "/var/log/caddy/*.log.*", "/var/log/xray/*.log.*", "/var/log/x-ui*.log.*", "/usr/local/x-ui/*.log.*",
            "/var/log/syslog.*", "/var/log/auth.log.*", "/var/log/kern.log.*", "/var/log/ufw.log.*",
            "/var/log/btmp.*", "/var/log/wtmp.*", "/var/log/dpkg.log.*", "/var/log/apt/*.log.*",
            "/var/log/fail2ban.log.*", "/var/log/unattended-upgrades/*.log.*",
            "/var/log/*.gz", "/var/log/*.1", "/var/log/*.old",
        ):
            for fp in glob.glob(pat):
                if os.path.isfile(fp) and not os.path.islink(fp):
                    try:
                        os.unlink(fp)
                    except Exception:
                        pass
        updated_items.append("logs")
    else:
        subprocess.run(["journalctl", "--vacuum-size=50M"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if shutil.which("apt-get"):
        subprocess.run(["apt-get", "clean"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(["apt-get", "-y", "-o", "DPkg::Lock::Timeout=90", "autoremove"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if clean_only:
            updated_items.append("apt-cache")
    if not clean_only:
        if shutil.which("apt-get") and apt_cnt > 0:
            try:
                subprocess.run(["apt-get", "-y", "-o", "DPkg::Lock::Timeout=120", "-o", "Dpkg::Options::=--force-confdef", "-o", "Dpkg::Options::=--force-confold", "upgrade"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=240)
                subprocess.run(["apt-get", "-y", "-o", "DPkg::Lock::Timeout=90", "autoremove"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
                updated_items.append(f"apt({{apt_cnt}})")
            except Exception:
                pass
        if xui_need and xui_tag and os.path.exists("/usr/local/x-ui/x-ui"):
            try:
                dl_url = f"https://github.com/MHSanaei/3x-ui/releases/download/{{xui_tag}}/x-ui-linux-{{arch}}.tar.gz"
                with tempfile.TemporaryDirectory() as td:
                    tgz = os.path.join(td, "x-ui.tar.gz")
                    _download_fast(dl_url, tgz)
                    with tarfile.open(tgz, "r:gz") as tf:
                        if "filter" in __import__("inspect").signature(tf.extractall).parameters:
                            tf.extractall(td, filter="data")
                        else:
                            td_abs = os.path.abspath(td)
                            for mem in tf.getmembers():
                                mp = os.path.abspath(os.path.join(td_abs, mem.name))
                                if mp != td_abs and not mp.startswith(td_abs + os.sep):
                                    raise RuntimeError("Unsafe tar path: " + mem.name)
                            tf.extractall(td)
                    ex = os.path.join(td, "x-ui")
                    if os.path.exists(os.path.join(ex, "x-ui")):
                        subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        bak_x = "/usr/local/x-ui.shytokryto.bak"
                        shutil.rmtree(bak_x, ignore_errors=True)
                        shutil.move("/usr/local/x-ui", bak_x)
                        shutil.move(ex, "/usr/local/x-ui")
                        os.chmod("/usr/local/x-ui/x-ui", 0o755)
                        if os.path.exists("/usr/local/x-ui/x-ui.sh"):
                            shutil.copy2("/usr/local/x-ui/x-ui.sh", "/usr/bin/x-ui")
                            os.chmod("/usr/bin/x-ui", 0o755)
                        for fn in os.listdir("/usr/local/x-ui/bin"):
                            if fn.startswith("xray"):
                                os.chmod(os.path.join("/usr/local/x-ui/bin", fn), 0o755)
                        xui_db_up = "/etc/x-ui/x-ui.db"
                        if os.path.exists(xui_db_up):
                            import sqlite3
                            con_up = None
                            try:
                                con_up = sqlite3.connect(xui_db_up)
                                tbls_up = {{r[0] for r in con_up.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}}
                                if "clients" in tbls_up and "client_inbounds" in tbls_up:
                                    now_ms_up = int(time.time() * 1000)
                                    cl_row_up = con_up.execute("SELECT id FROM clients WHERE enable=1 ORDER BY id ASC LIMIT 1").fetchone()
                                    if cl_row_up is None:
                                        cl_row_up = con_up.execute("SELECT id FROM clients ORDER BY id ASC LIMIT 1").fetchone()
                                    if cl_row_up is not None:
                                        cid_up = int(cl_row_up[0])
                                        con_up.execute("UPDATE clients SET flow='', enable=1 WHERE id=?", (cid_up,))
                                        con_up.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
                                        for ib_id, ib_st_raw in con_up.execute("SELECT id, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC").fetchall():
                                            try:
                                                ib_net = str((json.loads(ib_st_raw or "{{}}")).get("network") or "tcp").lower()
                                            except Exception:
                                                ib_net = "tcp"
                                            ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
                                            con_up.execute(
                                                "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                                                (cid_up, int(ib_id), ib_flow, now_ms_up),
                                            )
                                        con_up.commit()
                            except Exception:
                                pass
                            finally:
                                if con_up is not None:
                                    try:
                                        con_up.close()
                                    except Exception:
                                        pass
                        subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        if subprocess.run(["systemctl", "is-active", "x-ui"], text=True, capture_output=True).stdout.strip() != "active":
                            shutil.rmtree("/usr/local/x-ui", ignore_errors=True)
                            shutil.move(bak_x, "/usr/local/x-ui")
                            if os.path.exists("/usr/local/x-ui/x-ui.sh"):
                                shutil.copy2("/usr/local/x-ui/x-ui.sh", "/usr/bin/x-ui")
                                os.chmod("/usr/bin/x-ui", 0o755)
                            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        else:
                            updated_items.append(f"3x-ui({{xui_tag}})")
            except Exception:
                pass
        if hy_need and hy_tag and os.path.exists("/usr/local/bin/hysteria"):
            try:
                enc_t = urllib.parse.quote(hy_tag, safe="")
                hy_url = f"https://github.com/apernet/hysteria/releases/download/{{enc_t}}/hysteria-linux-{{arch}}"
                tmp_h = "/usr/local/bin/hysteria.new"
                _download_fast(hy_url, tmp_h)
                os.chmod(tmp_h, 0o755)
                if subprocess.run([tmp_h, "version"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=4).returncode == 0:
                    shutil.copy2("/usr/local/bin/hysteria", "/usr/local/bin/hysteria.shytokryto.bak")
                    os.replace(tmp_h, "/usr/local/bin/hysteria")
                    updated_items.append(f"hysteria({{hy_tag.split('/')[-1]}})")
                else:
                    os.unlink(tmp_h)
            except Exception:
                pass
    if not clean_only:
        subprocess.run(["systemctl", "restart", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if uses_custom_sni:
            if os.path.exists("/etc/caddy/Caddyfile"):
                subprocess.run(["systemctl", "restart", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/hysteria/config.yaml"):
                subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/systemd/system/shytokryto-subgen.timer"):
                subprocess.run(["systemctl", "enable", "--now", "shytokryto-subgen.timer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                subprocess.run(["systemctl", "start", "shytokryto-subgen.service"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        if os.path.exists("/usr/local/x-ui/x-ui") and not svc_active("x-ui"):
            subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if uses_custom_sni:
            if os.path.exists("/etc/caddy/Caddyfile") and not svc_active("caddy"):
                subprocess.run(["systemctl", "start", "caddy"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/hysteria/config.yaml") and not svc_active("hysteria-server"):
                subprocess.run(["systemctl", "start", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if os.path.exists("/etc/systemd/system/shytokryto-subgen.timer") and not svc_active("shytokryto-subgen.timer"):
                subprocess.run(["systemctl", "enable", "--now", "shytokryto-subgen.timer"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
res["updatedItems"] = ", ".join(updated_items)
""" + "\n" + _VPS_TELEMETRY_PY + "\n_collect_telemetry(res)\nprint(json.dumps(res))\n"
        b64 = base64.b64encode(upd_py.encode("utf-8")).decode("ascii")
        res = _run_ssh_command(ssh_target, f"echo '{b64}' | base64 -d | python3", ssh_key=ssh_key, timeout=60 if clean_only else 420)
        if res.returncode != 0 or "{" not in (res.stdout or ""):
            print(f"{err_tag()} SSH ({ssh_target}): {(res.stderr or 'update failed').strip()}", file=sys.stderr)
            return 1
        snap = json.loads(res.stdout[res.stdout.index("{"):])
        persisted = _save_vps_health_snapshot(state, snap)
        post_app_notification()
        out_p = {
            "ok": True,
            "alreadyUpToDate": bool(snap.get("alreadyUpToDate")),
            "updatedItems": str(snap.get("updatedItems") or ""),
            "checkedAt": int(persisted["fetchedAt"]),
            "checkedFormatted": _fmt_ts(persisted["fetchedAt"]),
        }
        if getattr(args, "json", False):
            print(json.dumps(out_p, ensure_ascii=False, indent=2))
        elif clean_only:
            print("[OK] " + tr("Все логи и кэш на VPS очищены без перезапуска туннеля", "All VPS logs & cache cleared without restarting the tunnel"))
        elif out_p["alreadyUpToDate"]:
            print("[OK] " + tr("Повторная проверка: стек VPS уже обновлён и все службы активны — перезапуск не потребовался", "Re-checked: VPS stack is already up to date — no restart needed"))
        else:
            items_s = out_p["updatedItems"] or "checked"
            print(f"[OK] VPS updated ({items_s}) | {_fmt_ts(persisted['fetchedAt'])}")
        return 0

    if vcmd in ("set", "add"):
        ssh_target = str(args.ssh_target or "").strip()
        ssh_key = str(getattr(args, "key", "") or "").strip()
        res = _fetch_vps_server_export(ssh_target, ssh_key=ssh_key, timeout=25)
        if res.returncode != 0:
            print(f"{err_tag()} SSH ({ssh_target}): {res.stderr.strip() or 'connection failed'}", file=sys.stderr)
            return 1
        try:
            exported = json.loads(res.stdout.strip() or "{}")
        except Exception as exc:
            print(f"{err_tag()} Invalid server export JSON: {exc}", file=sys.stderr)
            return 1
        if not exported.get("serverIp") or not exported.get("uuid") or not exported.get("publicKey"):
            print(f"{err_tag()} {tr('На сервере не найден /root/shytokryto-server-export.json. Сначала запусти vps/setup-vps.sh на VPS.', 'Missing /root/shytokryto-server-export.json on server. Run vps/setup-vps.sh first.')}", file=sys.stderr)
            return 1

        alias_target = _ensure_ssh_config_alias(
            ssh_target,
            exported.get("serverIp", ""),
            exported.get("vpsCountryCode", "DE"),
            ssh_key,
        )
        vps_info = {
            "serverIp": str(exported.get("serverIp") or ""),
            "visionPort": str(exported.get("visionPort") or exported.get("serverPort") or "443"),
            "xhttpPort": str(exported.get("xhttpPort") or "8443"),
            "panelPort": str(exported.get("panelPort") or "33489"),
            "serverName": str(exported.get("serverName") or ""),
            "vpsCountryCode": str(exported.get("vpsCountryCode") or "DE").upper(),
            "transport": "tcp",
            "xhttpPath": str(exported.get("xhttpPath") or "/api/v2/stream"),
            "fingerprint": str(exported.get("fingerprint") or "chrome"),
            "uuid": str(exported.get("uuid") or ""),
            "publicKey": str(exported.get("publicKey") or ""),
            "shortId": str(exported.get("shortId") or ""),
            "hy2Password": str(exported.get("hy2Password") or ""),
            "panel3xuiPath": str(exported.get("panel3xuiPath") or ""),
            "panel3xuiUsername": str(exported.get("panel3xuiUsername") or ""),
            "panel3xuiPassword": str(exported.get("panel3xuiPassword") or ""),
            "sshTarget": alias_target,
            "sshKeyPath": ssh_key,
            "remoteSingBoxUrl": str(exported.get("remoteSingBoxUrl") or ""),
        }
        _sync_active_vps_flat_fields(state, vps_info, rt=rt)
        if "sniFallbackEnabled" in exported:
            state["sniFallbackEnabled"] = bool(exported.get("sniFallbackEnabled"))
        if str(exported.get("sniFallbackDomain") or "").strip():
            state["sniFallbackDomain"] = str(exported["sniFallbackDomain"]).strip()
        if str(exported.get("fallbackVisionPort") or "").strip():
            state["fallbackVisionPort"] = str(exported["fallbackVisionPort"]).strip()
        pulled_sni = vps_info["serverName"].strip()
        if _is_foreign_or_missing_sni(pulled_sni, vps_info["serverIp"]):
            state["selfSniEnabled"] = False
            if pulled_sni:
                state["foreignSniDomain"] = pulled_sni
        elif pulled_sni:
            state["selfSniEnabled"] = True
            state["savedCustomSniDomain"] = pulled_sni
        save_runtime_secrets(rt)
        has_vpn = _has_vpn_configured(state, rt)
        prof = get_active_profile(state)
        cur_mode = str(prof.get("routingMode") or "").strip()
        if cur_mode in ("", "vpn_only") or (cur_mode == "dual" and not has_vpn):
            prof["routingMode"] = "dual" if has_vpn else "vps_only"

        save_config_state(state)
        _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False)), check=False)
        _push_subgen_state_to_vps(state, rt=rt)
        post_app_notification()
        if getattr(args, "json", False):
            print(json.dumps({
                "ok": True,
                "country": vps_info["vpsCountryCode"],
                "sshTarget": vps_info["sshTarget"],
                "mode": prof.get("routingMode"),
                "visionPort": vps_info["visionPort"],
                "xhttpPort": vps_info["xhttpPort"],
                "hasHysteria2": bool(vps_info["hy2Password"]),
            }, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] VPS ({vps_info['vpsCountryCode']}) synced via SSH ({vps_info['sshTarget']})")
        return 0

    if vcmd == "sync":
        if not str(state.get("sshTarget") or state.get("serverIp") or "").strip():
            msg = tr("VPS не настроен.", "No VPS configured.")
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {msg}", file=sys.stderr)
            return 1
        if not getattr(args, "profile_only", False):
            ssh_t = _vps_resolved_ssh_target(state)
            ssh_k = str(state.get("sshKeyPath") or "").strip()
            r_exp = _fetch_vps_server_export(ssh_t, ssh_key=ssh_k, timeout=25)
            if r_exp.returncode == 0:
                try:
                    exported = json.loads((r_exp.stdout or "").strip() or "{}")
                except Exception:
                    exported = {}
                if exported.get("serverIp") and exported.get("uuid") and exported.get("publicKey"):
                    candidate = {
                        "serverIp": str(exported.get("serverIp") or ""),
                        "visionPort": str(exported.get("visionPort") or exported.get("serverPort") or "443"),
                        "xhttpPort": str(exported.get("xhttpPort") or "8443"),
                        "panelPort": str(exported.get("panelPort") or "33489"),
                        "serverName": str(exported.get("serverName") or ""),
                        "vpsCountryCode": str(exported.get("vpsCountryCode") or "DE").upper(),
                        "uuid": str(exported.get("uuid") or ""),
                        "publicKey": str(exported.get("publicKey") or ""),
                        "shortId": str(exported.get("shortId") or ""),
                        "hy2Password": str(exported.get("hy2Password") or ""),
                        "panel3xuiPath": str(exported.get("panel3xuiPath") or ""),
                        "panel3xuiUsername": str(exported.get("panel3xuiUsername") or ""),
                        "panel3xuiPassword": str(exported.get("panel3xuiPassword") or ""),
                        "remoteSingBoxUrl": str(exported.get("remoteSingBoxUrl") or ""),
                        "sniFallbackEnabled": bool(exported.get("sniFallbackEnabled", state.get("sniFallbackEnabled", False))),
                        "sniFallbackDomain": str(exported.get("sniFallbackDomain") or state.get("sniFallbackDomain") or rt.get("sniFallbackDomain") or ""),
                        "fallbackVisionPort": str(exported.get("fallbackVisionPort") or state.get("fallbackVisionPort") or rt.get("fallbackVisionPort") or "8444"),
                    }
                    changed_keys = (
                        str(state.get("serverIp") or "") != candidate["serverIp"]
                        or str(state.get("visionPort") or "") != candidate["visionPort"]
                        or str(state.get("xhttpPort") or "") != candidate["xhttpPort"]
                        or str(state.get("panelPort") or "") != candidate["panelPort"]
                        or str(state.get("serverName") or "") != candidate["serverName"]
                        or str(state.get("vpsCountryCode") or "DE").upper() != candidate["vpsCountryCode"]
                        or str(rt.get("uuid") or "") != candidate["uuid"]
                        or str(rt.get("publicKey") or "") != candidate["publicKey"]
                        or str(rt.get("shortId") or "") != candidate["shortId"]
                        or str(rt.get("hy2Password") or "") != candidate["hy2Password"]
                        or str(rt.get("panel3xuiPath") or "") != candidate["panel3xuiPath"]
                        or str(rt.get("panel3xuiUsername") or "") != candidate["panel3xuiUsername"]
                        or str(rt.get("panel3xuiPassword") or "") != candidate["panel3xuiPassword"]
                        or bool(state.get("sniFallbackEnabled", False)) != candidate["sniFallbackEnabled"]
                        or str(state.get("sniFallbackDomain") or rt.get("sniFallbackDomain") or "") != candidate["sniFallbackDomain"]
                        or str(state.get("fallbackVisionPort") or rt.get("fallbackVisionPort") or "8444") != candidate["fallbackVisionPort"]
                    )
                    if changed_keys:
                        alias_target = _ensure_ssh_config_alias(
                            ssh_t, candidate["serverIp"], candidate["vpsCountryCode"], ssh_k
                        )
                        vps_info = dict(candidate)
                        vps_info.update({
                            "transport": "tcp",
                            "xhttpPath": str(exported.get("xhttpPath") or "/api/v2/stream"),
                            "fingerprint": str(exported.get("fingerprint") or "chrome"),
                            "sshTarget": alias_target,
                            "sshKeyPath": ssh_k,
                        })
                        _sync_active_vps_flat_fields(state, vps_info, rt=rt)
                        state["sniFallbackEnabled"] = bool(candidate["sniFallbackEnabled"])
                        state["sniFallbackDomain"] = candidate["sniFallbackDomain"]
                        state["fallbackVisionPort"] = candidate["fallbackVisionPort"]
                        pulled_sni = vps_info["serverName"].strip()
                        if _is_foreign_or_missing_sni(pulled_sni, vps_info["serverIp"]):
                            state["selfSniEnabled"] = False
                            if pulled_sni:
                                state["foreignSniDomain"] = pulled_sni
                        elif pulled_sni:
                            state["selfSniEnabled"] = True
                            state["savedCustomSniDomain"] = pulled_sni
                        save_runtime_secrets(rt)
                        save_config_state(state)
                        _sync_vault_from_runtime()
                        apply_script = resolve_apply_script()
                        if apply_script.exists():
                            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False)), check=False)
        ok_sync, msg_sync = _push_subgen_state_to_vps(state, rt=rt)
        post_app_notification()
        if getattr(args, "json", False):
            print(json.dumps({"ok": ok_sync, "message": msg_sync}, ensure_ascii=False, indent=2))
        elif ok_sync:
            print(f"[OK] {msg_sync}")
        else:
            print(f"{err_tag()} {msg_sync}", file=sys.stderr)
        return 0 if ok_sync else 1

    if vcmd == "clear":
        _sync_active_vps_flat_fields(
            state,
            {"visionPort": "443", "xhttpPort": "8443", "panelPort": "33489", "vpsCountryCode": "DE", "transport": "tcp", "xhttpPath": "/api/v2/stream", "fingerprint": "chrome"},
            rt=rt,
        )
        state["savedCustomSniDomain"] = ""
        state["foreignSniDomain"] = ""
        state["sniFallbackDomain"] = ""
        state["fallbackVisionPort"] = "8444"
        state["selfSniEnabled"] = True
        state["sniFallbackEnabled"] = False
        for rtk in ("foreignSniDomain", "savedCustomSniDomain", "sniFallbackDomain", "fallbackVisionPort"):
            rt.pop(rtk, None)
        save_runtime_secrets(rt)
        prof = get_active_profile(state)
        if _has_vpn_configured(state, rt):
            prof["routingMode"] = "vpn_only"
        save_config_state(state)
        _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False)), check=False)
        post_app_notification()
        print(f"[OK] {tr('Параметры VPS очищены', 'VPS settings cleared')}")
        return 0

    if vcmd == "clean-other-macs":
        ssh_target = _vps_resolved_ssh_target(state)
        if not ssh_target:
            msg = tr("VPS не настроен.", "No VPS configured.")
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {msg}", file=sys.stderr)
            return 1
        if not _confirm_destructive_cli(
            tr("Удалить профили ДРУГИХ Mac и лишние /sub-*/ ссылки с VPS?", "Remove OTHER Macs' profiles and unused /sub-*/ URLs from VPS?"),
            yes=getattr(args, "yes", False),
        ):
            print(f"{err_tag()} {tr('Отменено (передай --yes для подтверждения)', 'Cancelled (pass --yes to confirm)')}", file=sys.stderr)
            return 1
        profs = state.get("profiles") or []
        rt_cln = load_runtime_secrets()
        tok_map_cln = rt_cln.get("remoteSubTokensByProfileId") if isinstance(rt_cln.get("remoteSubTokensByProfileId"), dict) else {}
        my_toks = []
        active_pid_cln = str(state.get("activeProfileId") or "").strip()
        active_tok_cln = ""
        for p in profs:
            if not isinstance(p, dict):
                continue
            pid = str(p.get("id") or "").strip()
            tok = str(tok_map_cln.get(pid) or p.get("remoteSubToken") or "").strip()
            if tok:
                my_toks.append(tok)
                if pid == active_pid_cln or not active_tok_cln:
                    active_tok_cln = tok
        payload = {
            "clientInstanceId": get_client_instance_id(),
            "profileIds": [str(p.get("id") or "").strip() for p in profs if isinstance(p, dict) and p.get("id")],
            "myTokens": list(dict.fromkeys(my_toks)),
            "activeToken": active_tok_cln,
        }
        remote_py = """
import glob, json, os, shutil, sys
d = json.loads(sys.stdin.read() or "{}")
cid = "".join(c for c in str(d.get("clientInstanceId") or "").lower() if c.isalnum() or c in "_-")
my_pids_low = set(str(x).strip().lower() for x in (d.get("profileIds") or []) if str(x).strip())
my_toks = set(str(x).strip() for x in (d.get("myTokens") or []) if str(x).strip())
active_tok = str(d.get("activeToken") or "").strip()
prof_dir = "/etc/shytokryto/profiles"
www_root = "/var/www/shytokryto"
del_pf = 0
del_dirs = 0
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        bn = os.path.basename(pf)
        keep = (cid and bn.startswith(f"{cid}__")) or ("__" not in bn and bn[:-5].lower() in my_pids_low)
        if not keep:
            try:
                os.unlink(pf)
                del_pf += 1
            except Exception:
                pass
surviving = set()
for jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
    if not os.path.exists(jp):
        continue
    try:
        j_obj = json.load(open(jp, encoding="utf-8"))
        if not isinstance(j_obj, dict):
            continue
        t = str(j_obj.get("subToken") or j_obj.get("remoteSubToken") or "").strip()
        if t and t not in my_toks:
            if active_tok and jp.endswith("subgen.json"):
                j_obj["subToken"] = active_tok
                j_obj["remoteSubToken"] = active_tok
                j_obj["outputPath"] = f"{www_root}/sub-{active_tok}/sing-box.json"
                j_obj["outputMihomoPath"] = f"{www_root}/sub-{active_tok}/mihomo.yaml"
                j_obj.pop("remoteSingBoxUrl", None)
                surviving.add(active_tok)
            else:
                for k in ("subToken", "remoteSubToken", "outputPath", "outputMihomoPath", "remoteSingBoxUrl"):
                    j_obj.pop(k, None)
            open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(j_obj, indent=2, ensure_ascii=False) + "\\n")
            os.chmod(jp + ".tmp", 0o600)
            os.replace(jp + ".tmp", jp)
        elif t and jp.endswith("subgen.json"):
            surviving.add(t)
    except Exception:
        pass
if os.path.isdir(prof_dir):
    for pf in glob.glob(os.path.join(prof_dir, "*.json")):
        try:
            t = str(json.load(open(pf, encoding="utf-8")).get("subToken") or "").strip()
            if t: surviving.add(t)
        except Exception:
            pass
if os.path.isdir(www_root):
    for sd in glob.glob(os.path.join(www_root, "sub-*")):
        bn = os.path.basename(sd)
        tok = bn[4:] if bn.startswith("sub-") else ""
        if tok and tok not in surviving:
            shutil.rmtree(sd, ignore_errors=True)
            del_dirs += 1
print(json.dumps({"deletedProfiles": del_pf, "deletedDirs": del_dirs}))
"""
        b64 = base64.b64encode(remote_py.encode("utf-8")).decode("ascii")
        res = _run_ssh_command(
            ssh_target,
            f"/usr/bin/python3 -c \"import base64; exec(base64.b64decode('{b64}').decode())\"",
            ssh_key=str(state.get("sshKeyPath") or "").strip(),
            input_data=json.dumps(payload),
            timeout=20,
        )
        if res.returncode != 0 or "{" not in (res.stdout or ""):
            err_msg = f"SSH ({ssh_target}): {(res.stderr or 'clean failed').strip()}"
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": err_msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {err_msg}", file=sys.stderr)
            return 1
        info = json.loads(res.stdout[res.stdout.index("{"):])
        info["ok"] = True
        if getattr(args, "json", False):
            print(json.dumps(info, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] {tr('Удалено чужих профилей', 'Removed other Macs profiles')}: {info['deletedProfiles']}, {tr('ссылок', 'links')}: {info['deletedDirs']}")
        return 0

    if vcmd == "sni-fallback":
        action = str(getattr(args, "action", "status") or "status").strip().lower()
        cur_dom = str(state.get("sniFallbackDomain") or rt.get("sniFallbackDomain") or "dl.google.com").strip() or "dl.google.com"
        cur_port = int(str(state.get("fallbackVisionPort") or rt.get("fallbackVisionPort") or "8444").strip() or "8444")
        if action == "status":
            info = {
                "enabled": bool(state.get("sniFallbackEnabled", False)),
                "domain": cur_dom,
                "port": cur_port,
            }
            if getattr(args, "json", False):
                print(json.dumps(info, ensure_ascii=False, indent=2))
            else:
                st_txt = tr("вкл", "on") if info["enabled"] else tr("выкл", "off")
                print(f"Fallback SNI ({info['port']}/tcp): {st_txt} | SNI: {info['domain']}")
            return 0

        ssh_target = _vps_resolved_ssh_target(state)
        if not ssh_target:
            msg = tr("VPS не настроен.", "No VPS configured.")
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {msg}", file=sys.stderr)
            return 1

        enabled_fb = (action == "on")
        raw_dom = str(getattr(args, "domain", "") or "").strip().lower()
        raw_dom = raw_dom.removeprefix("https://").removeprefix("http://").strip("/ ")
        dom_fb = raw_dom or cur_dom or "dl.google.com"
        arg_port = int(getattr(args, "port", 0) or 0)
        port_fb = arg_port if arg_port > 0 else cur_port
        prim_port = int(str(state.get("visionPort") or state.get("serverPort") or "443").strip() or "443")

        fb_py = r"""
import copy, json, os, secrets, shutil, socket, sqlite3, subprocess, sys, time

cfg = json.loads(sys.stdin.read() or "{}")
enabled = bool(cfg.get("enabled", False))
dom = str(cfg.get("domain") or "dl.google.com").strip()
fb_port = int(cfg.get("fallbackPort") or 8444)
prim_port = int(cfg.get("primaryPort") or 443)

db = "/etc/x-ui/x-ui.db"
if not os.path.exists(db):
    print("NO_XUI_DB", file=sys.stderr)
    sys.exit(2)

subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
con = None
try:
    con = sqlite3.connect(db)
    tbls = {r[0] for r in con.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
    cols = [r[1] for r in con.execute("PRAGMA table_info(inbounds)").fetchall()]
    con.execute("DELETE FROM inbounds WHERE port = ? OR remark = ?", (fb_port, "shytokryto-fallback-vision"))
    if "client_inbounds" in tbls:
        con.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")

    c_uuid = ""
    if "clients" in tbls:
        try:
            crow = con.execute("SELECT uuid FROM clients WHERE enable=1 AND uuid IS NOT NULL AND uuid != '' ORDER BY id ASC LIMIT 1").fetchone()
            if crow and crow[0]:
                c_uuid = str(crow[0]).strip()
        except Exception:
            pass

    if enabled:
        src = con.execute("SELECT user_id, settings, stream_settings, sniffing FROM inbounds WHERE port = ? AND protocol = 'vless' LIMIT 1", (prim_port,)).fetchone()
        if src is None:
            src = con.execute("SELECT user_id, settings, stream_settings, sniffing FROM inbounds WHERE protocol = 'vless' LIMIT 1").fetchone()
        if src is None:
            print("NO_PRIMARY_VLESS", file=sys.stderr)
            sys.exit(3)
        user_id, settings_s, stream_s, sniff_s = src
        sj = json.loads(settings_s or "{}")
        if not c_uuid:
            for cl in (sj.get("clients") or []):
                if isinstance(cl, dict) and cl.get("id"):
                    c_uuid = str(cl["id"]).strip()
                    break
        existing_emails = set()
        for em_row in con.execute("SELECT settings FROM inbounds WHERE settings IS NOT NULL").fetchall():
            try:
                for cl in ((json.loads(em_row[0] or "{}")).get("clients") or []):
                    if isinstance(cl, dict) and cl.get("email"):
                        existing_emails.add(str(cl["email"]).strip())
            except Exception:
                pass
        if "clients" in tbls:
            try:
                for cl_em_row in con.execute("SELECT email FROM clients WHERE email IS NOT NULL AND email != ''").fetchall():
                    existing_emails.add(str(cl_em_row[0]).strip())
            except Exception:
                pass
        raw_clients = [cl for cl in (sj.get("clients") or []) if isinstance(cl, dict)]
        if raw_clients:
            new_clients = []
            for idx_c, cl in enumerate(raw_clients):
                nc = copy.deepcopy(cl)
                nc["flow"] = "xtls-rprx-vision"
                cand_email = f"shytokryto-fallback-vision-{fb_port}" if idx_c == 0 else f"shytokryto-fallback-vision-{fb_port}-{idx_c + 1}"
                if cand_email in existing_emails:
                    cand_email = f"shytokryto-fallback-vision-{fb_port}-{secrets.token_hex(3)}"
                existing_emails.add(cand_email)
                nc["email"] = cand_email
                nc.setdefault("enable", True)
                new_clients.append(nc)
            sj["clients"] = new_clients
        elif c_uuid:
            cand_email = f"shytokryto-fallback-vision-{fb_port}"
            if cand_email in existing_emails:
                cand_email = f"shytokryto-fallback-vision-{fb_port}-{secrets.token_hex(3)}"
            sj["clients"] = [{"id": c_uuid, "flow": "xtls-rprx-vision", "email": cand_email, "enable": True}]
        sj.setdefault("decryption", "none")
        sj.setdefault("fallbacks", [])
        settings_s = json.dumps(sj, ensure_ascii=False)
        ss = json.loads(stream_s or "{}")
        ss["network"] = "tcp"
        ss["security"] = "reality"
        ss.pop("xhttpSettings", None)
        ss.pop("splithttpSettings", None)
        if not isinstance(ss.get("tcpSettings"), dict):
            ss["tcpSettings"] = {"acceptProxyProtocol": False, "header": {"type": "none"}}
        sock = ss.get("sockopt") if isinstance(ss.get("sockopt"), dict) else {}
        sock.setdefault("tcpKeepAliveIdle", 60)
        sock.setdefault("tcpKeepAliveInterval", 15)
        sock["tcpNoDelay"] = True
        ss["sockopt"] = sock
        rs = copy.deepcopy(ss.get("realitySettings") or {})
        rs["dest"] = f"{dom}:443"
        rs.pop("target", None)
        rs["serverNames"] = [dom]
        st = rs.get("settings")
        if isinstance(st, dict):
            st["serverName"] = ""
        ss["realitySettings"] = rs
        try:
            sn_obj = json.loads(sniff_s) if sniff_s else {"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"]}
        except Exception:
            sn_obj = {"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"]}
        sn_obj["routeOnly"] = True
        row_vals = {
            "user_id": user_id or 1,
            "up": 0,
            "down": 0,
            "total": 0,
            "remark": "shytokryto-fallback-vision",
            "enable": 1,
            "expiry_time": 0,
            "listen": "",
            "port": fb_port,
            "protocol": "vless",
            "settings": settings_s,
            "stream_settings": json.dumps(ss, ensure_ascii=False),
            "tag": f"inbound-{fb_port}",
            "sniffing": json.dumps(sn_obj, ensure_ascii=False),
            "allocate": '{"strategy":"always","refresh":5,"concurrency":3}',
        }
        insert_cols = [c for c in cols if c != "id" and c in row_vals]
        placeholders = ", ".join("?" for _ in insert_cols)
        con.execute(f"INSERT INTO inbounds ({', '.join(insert_cols)}) VALUES ({placeholders})", tuple(row_vals[c] for c in insert_cols))
        if shutil.which("ufw"):
            subprocess.run(["ufw", "allow", f"{fb_port}/tcp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        if shutil.which("ufw"):
            subprocess.run(["ufw", "delete", "allow", f"{fb_port}/tcp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    if "clients" in tbls and "client_inbounds" in tbls:
        now_ms = int(time.time() * 1000)
        cl_row = con.execute("SELECT id FROM clients WHERE enable=1 ORDER BY id ASC LIMIT 1").fetchone()
        if cl_row is None:
            cl_row = con.execute("SELECT id FROM clients ORDER BY id ASC LIMIT 1").fetchone()
        if cl_row is None and c_uuid:
            cl_cols = [r[1] for r in con.execute("PRAGMA table_info(clients)").fetchall()]
            new_cl = {
                "email": "shytokryto-vision",
                "sub_id": secrets.token_hex(8),
                "uuid": c_uuid,
                "flow": "",
                "enable": 1,
                "total_gb": 0,
                "expiry_time": 0,
                "limit_ip": 0,
                "created_at": now_ms,
                "updated_at": now_ms,
                "snapshot_revision": "",
            }
            ins_cl_cols = [c for c in cl_cols if c != "id" and c in new_cl]
            con.execute(
                f"INSERT INTO clients ({', '.join(ins_cl_cols)}) VALUES ({', '.join('?' for _ in ins_cl_cols)})",
                tuple(new_cl[c] for c in ins_cl_cols),
            )
            cid = int(con.execute("SELECT last_insert_rowid()").fetchone()[0])
        else:
            cid = int(cl_row[0]) if cl_row else None
        if cid is not None:
            con.execute("UPDATE clients SET flow='', enable=1 WHERE id=?", (cid,))
            con.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
            for ib_id, ib_st_raw in con.execute("SELECT id, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC").fetchall():
                try:
                    ib_net = str((json.loads(ib_st_raw or "{}")).get("network") or "tcp").lower()
                except Exception:
                    ib_net = "tcp"
                ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
                con.execute(
                    "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                    (cid, int(ib_id), ib_flow, now_ms),
                )

    con.commit()
finally:
    if con is not None:
        try:
            con.close()
        except Exception:
            pass
    subprocess.run(["systemctl", "start", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(25):
    try:
        with socket.create_connection(("127.0.0.1", prim_port), timeout=0.4):
            break
    except Exception:
        time.sleep(0.3)
print("OK")
"""
        b64 = base64.b64encode(fb_py.encode("utf-8")).decode("ascii")
        payload_in = json.dumps({"enabled": enabled_fb, "domain": dom_fb, "fallbackPort": port_fb, "primaryPort": prim_port})
        res = _run_ssh_command(
            ssh_target,
            f'python3 -c "$(echo \'{b64}\' | base64 -d)"',
            ssh_key=str(state.get("sshKeyPath") or "").strip(),
            input_data=payload_in,
            timeout=30,
        )
        if res.returncode != 0:
            err_msg = f"SSH ({ssh_target}): {(res.stderr or 'sni-fallback update failed').strip()}"
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": err_msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {err_msg}", file=sys.stderr)
            return 1
        state["sniFallbackEnabled"] = enabled_fb
        state["sniFallbackDomain"] = dom_fb
        state["fallbackVisionPort"] = str(port_fb)
        rt.pop("sniFallbackDomain", None)
        rt.pop("fallbackVisionPort", None)
        save_runtime_secrets(rt)
        save_config_state(state)
        _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False)), check=False)
        ok_push, msg_push = _push_subgen_state_to_vps(state, rt=rt)
        post_app_notification()
        out_fb = {
            "ok": ok_push,
            "enabled": enabled_fb,
            "domain": dom_fb,
            "port": port_fb,
            "syncMessage": msg_push,
        }
        if getattr(args, "json", False):
            print(json.dumps(out_fb, ensure_ascii=False, indent=2))
        elif ok_push:
            print(
                f"[OK] "
                + (
                    tr(f"Резервный SNI ({dom_fb} · {port_fb}/tcp) включён и синхронизирован", f"Fallback SNI ({dom_fb} · {port_fb}/tcp) enabled & synced")
                    if enabled_fb
                    else tr(f"Резервный SNI ({port_fb}/tcp) отключён и синхронизирован", f"Fallback SNI ({port_fb}/tcp) disabled & synced")
                )
            )
        else:
            print(f"{err_tag()} {msg_push}", file=sys.stderr)
        return 0 if ok_push else 1

    if vcmd == "rotate-keys":
        ssh_target = _vps_resolved_ssh_target(state)
        if not ssh_target:
            msg = tr("VPS не настроен.", "No VPS configured.")
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {msg}", file=sys.stderr)
            return 1
        if not _confirm_destructive_cli(
            tr(
                "Перевыпустить VLESS UUID, Reality Short ID, пароль Hysteria2 и все HTTPS-ссылки профилей (/sub-<token>/) на VPS? Все ранее выданные конфиги и QR-коды перестанут работать.",
                "Rotate VLESS UUID, Reality Short ID, Hysteria2 password, and all profile /sub-<token>/ URLs on VPS? Previously shared configs and QR codes will stop working.",
            ),
            yes=getattr(args, "yes", False),
        ):
            print(f"{err_tag()} {tr('Отменено (передай --yes для подтверждения)', 'Cancelled (pass --yes to confirm)')}", file=sys.stderr)
            return 1

        profs_rot = state.get("profiles") or []
        tok_map_rot = dict(rt.get("remoteSubTokensByProfileId")) if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
        old_tokens_rot = []
        new_tokens_rot = {}
        active_pid_rot = str(state.get("activeProfileId") or "").strip()
        new_active_tok_rot = ""
        leg_rt_tok = _extract_sub_token_from_url(rt.get("remoteSingBoxUrl") or "")
        if leg_rt_tok:
            old_tokens_rot.append(leg_rt_tok)
        for p in profs_rot:
            if not isinstance(p, dict):
                continue
            pid = str(p.get("id") or "").strip()
            if not pid:
                continue
            cur_t = str(tok_map_rot.get(pid) or p.get("remoteSubToken") or "").strip()
            if cur_t:
                old_tokens_rot.append(cur_t)
            fresh_t = secrets.token_hex(32)
            new_tokens_rot[pid] = fresh_t
            if pid == active_pid_rot or not new_active_tok_rot:
                new_active_tok_rot = fresh_t

        rport = int(str(state.get("panelPort") or "33489").strip() or "33489")
        rot_payload = json.dumps({
            "oldTokens": list(dict.fromkeys(old_tokens_rot)),
            "newActiveToken": new_active_tok_rot,
        })
        remote_py = f"""
import grp, json, os, re, shutil, socket, sqlite3, subprocess, sys, time, uuid as uuid_mod
req_in = json.loads(sys.stdin.read() or "{{}}")
old_tokens_in = set(str(x).strip() for x in (req_in.get("oldTokens") or []) if str(x).strip())
new_active_tok = str(req_in.get("newActiveToken") or "").strip()
remote_port = {rport}
new_uuid = str(uuid_mod.uuid4())
new_short = str(__import__("secrets").token_hex(4))
new_hy2 = ""
db = "/etc/x-ui/x-ui.db"
if not os.path.exists(db):
    raise SystemExit(1)
subprocess.run(["systemctl", "stop", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
con = None
try:
    con = sqlite3.connect(db)
    cur = con.cursor()
    tbls = {{r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}}
    all_inbounds = cur.execute("SELECT id, remark, settings, stream_settings FROM inbounds").fetchall()
    has_sh_marked = any(str(rm or "").strip().lower().startswith("shytokryto") for _, rm, _, _ in all_inbounds)
    target_emails = set()
    old_uuids = set()
    for row_id, remark, s_raw, st_raw in all_inbounds:
        if has_sh_marked and not str(remark or "").strip().lower().startswith("shytokryto"):
            continue
        changed = False
        try:
            s_obj = json.loads(s_raw) if s_raw else {{}}
            clients = s_obj.get("clients")
            if isinstance(clients, list):
                for cl in clients:
                    if isinstance(cl, dict) and "id" in cl:
                        if str(cl["id"]).strip():
                            old_uuids.add(str(cl["id"]).strip())
                        if str(cl.get("email") or "").strip():
                            target_emails.add(str(cl["email"]).strip())
                        cl["id"] = new_uuid
                        changed = True
        except Exception:
            s_obj = None
        try:
            st_obj = json.loads(st_raw) if st_raw else {{}}
            rs = st_obj.get("realitySettings")
            if isinstance(rs, dict) and "shortIds" in rs:
                rs["shortIds"] = [new_short]
                changed = True
        except Exception:
            st_obj = None
        if changed:
            cur.execute(
                "UPDATE inbounds SET settings=?, stream_settings=? WHERE id=?",
                (json.dumps(s_obj) if s_obj is not None else s_raw, json.dumps(st_obj) if st_obj is not None else st_raw, row_id),
            )
    if "clients" in tbls:
        cl_conds = []
        cl_params = [new_uuid]
        if target_emails:
            ph = ",".join("?" for _ in target_emails)
            cl_conds.append(f"email IN ({{ph}})")
            cl_params.extend(sorted(target_emails))
        if old_uuids:
            ph = ",".join("?" for _ in old_uuids)
            cl_conds.append(f"uuid IN ({{ph}})")
            cl_params.extend(sorted(old_uuids))
        where_sql = ("(" + " OR ".join(cl_conds) + ")") if cl_conds else "email LIKE 'shytokryto%'"
        cur.execute(f"UPDATE clients SET uuid=?, flow='', enable=1 WHERE {{where_sql}}", tuple(cl_params))
        if "client_inbounds" in tbls:
            now_ms = int(time.time() * 1000)
            cl_row = cur.execute("SELECT id FROM clients WHERE uuid=? ORDER BY id ASC LIMIT 1", (new_uuid,)).fetchone()
            if cl_row is None:
                cl_row = cur.execute("SELECT id FROM clients ORDER BY id ASC LIMIT 1").fetchone()
            if cl_row is not None:
                cid = int(cl_row[0])
                cur.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
                ib_sql = (
                    "SELECT id, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 AND remark LIKE 'shytokryto%' ORDER BY id ASC"
                    if has_sh_marked
                    else "SELECT id, stream_settings FROM inbounds WHERE protocol='vless' AND enable=1 ORDER BY id ASC"
                )
                for ib_id, ib_st_raw in cur.execute(ib_sql).fetchall():
                    try:
                        ib_net = str((json.loads(ib_st_raw or "{{}}")).get("network") or "tcp").lower()
                    except Exception:
                        ib_net = "tcp"
                    ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
                    cur.execute(
                        "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
                        (cid, int(ib_id), ib_flow, now_ms),
                    )
    hy_p = "/etc/hysteria/config.yaml"
    hy_new = None
    if os.path.exists(hy_p):
        hy_raw = open(hy_p, encoding="utf-8", errors="ignore").read()
        cand_hy2 = __import__("secrets").token_urlsafe(24)
        hy_new, n_sub = re.subn(r"(^auth:\\n(?:\\s+.*\\n)*?\\s+password:\\s*).+$", r"\\g<1>" + cand_hy2, hy_raw, count=1, flags=re.M)
        if n_sub == 0:
            raise SystemExit("HY2_PASSWORD_PATTERN_NOT_FOUND")
        new_hy2 = cand_hy2
    con.commit()
    con.close()
    con = None
    if hy_new is not None:
        open(hy_p + ".tmp", "w", encoding="utf-8").write(hy_new)
        try:
            hy_gid = grp.getgrnam("hysteria").gr_gid
            os.chown(hy_p + ".tmp", 0, hy_gid)
            os.chmod(hy_p + ".tmp", 0o640)
        except KeyError:
            os.chmod(hy_p + ".tmp", 0o600)
        os.replace(hy_p + ".tmp", hy_p)
        subprocess.run(["systemctl", "restart", "hysteria-server"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    www_root = "/var/www/shytokryto"
    purge_toks = set(old_tokens_in)
    for jp in ("/etc/shytokryto/subgen.json", "/root/shytokryto-server-export.json"):
        if os.path.exists(jp):
            try:
                obj = json.load(open(jp, encoding="utf-8"))
                prev_tok = str(obj.get("subToken") or obj.get("remoteSubToken") or "").strip()
                if prev_tok:
                    purge_toks.add(prev_tok)
                obj["uuid"] = new_uuid
                obj["shortId"] = new_short
                if new_hy2:
                    obj["hy2Password"] = new_hy2
                if new_active_tok and jp.endswith("subgen.json"):
                    obj["subToken"] = new_active_tok
                    obj["remoteSubToken"] = new_active_tok
                    obj["outputPath"] = f"{{www_root}}/sub-{{new_active_tok}}/sing-box.json"
                    obj["outputMihomoPath"] = f"{{www_root}}/sub-{{new_active_tok}}/mihomo.yaml"
                    obj.pop("remoteSingBoxUrl", None)
                else:
                    for k in ("subToken", "remoteSubToken", "outputPath", "outputMihomoPath", "remoteSingBoxUrl"):
                        obj.pop(k, None)
                open(jp + ".tmp", "w", encoding="utf-8").write(json.dumps(obj, indent=2, ensure_ascii=False) + "\\n")
                os.chmod(jp + ".tmp", 0o600)
                os.replace(jp + ".tmp", jp)
            except Exception:
                pass
    for old_tok in purge_toks:
        if old_tok and old_tok != new_active_tok:
            shutil.rmtree(os.path.join(www_root, f"sub-{{old_tok}}"), ignore_errors=True)
finally:
    if con is not None:
        try:
            con.close()
        except Exception:
            pass
    subprocess.run(["systemctl", "restart", "x-ui"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(25):
    try:
        with socket.create_connection(("127.0.0.1", remote_port), timeout=0.5):
            break
    except Exception:
        time.sleep(0.2)
print(json.dumps({{"uuid": new_uuid, "shortId": new_short, "hy2Password": new_hy2}}))
"""
        b64 = base64.b64encode(remote_py.encode("utf-8")).decode("ascii")
        res = _run_ssh_command(
            ssh_target,
            f"/usr/bin/python3 -c \"import base64; exec(base64.b64decode('{b64}').decode())\"",
            ssh_key=str(state.get("sshKeyPath") or "").strip(),
            input_data=rot_payload,
            timeout=35,
        )
        if res.returncode != 0 or "{" not in (res.stdout or ""):
            err_msg = f"SSH ({ssh_target}): {(res.stderr or 'key rotation failed').strip()}"
            if getattr(args, "json", False):
                print(json.dumps({"ok": False, "error": err_msg}, ensure_ascii=False))
            else:
                print(f"{err_tag()} {err_msg}", file=sys.stderr)
            return 1
        creds = json.loads(res.stdout[res.stdout.index("{"):])
        rt["uuid"] = str(creds["uuid"])
        rt["shortId"] = str(creds["shortId"])
        rt["hy2Password"] = str(creds.get("hy2Password") or "")
        for pid, fresh_t in new_tokens_rot.items():
            tok_map_rot[pid] = fresh_t
        rt["remoteSubTokensByProfileId"] = tok_map_rot
        rt.pop("remoteSingBoxUrl", None)
        for p in profs_rot:
            if isinstance(p, dict):
                p.pop("remoteSubToken", None)
        save_runtime_secrets(rt)
        save_config_state(state)
        _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=bool(getattr(args, "json", False)), check=False)
        ok_push, msg_push = _push_subgen_state_to_vps(state, rt=rt)
        post_app_notification()
        if getattr(args, "json", False):
            print(json.dumps({"ok": True, "remoteSynced": ok_push, "message": msg_push}, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] {tr('Ключи VPS и ссылки профилей перевыпущены, старые доступы отозваны', 'VPS keys & profile URLs rotated; previously shared configs revoked')}")
        return 0

    return 1


def _resolve_rule_target(raw_target):
    t = str(raw_target or "").strip()
    low = t.lower()
    if low in ("other", "другие", "exceptions", "исключения", "⭐ исключения"):
        return "⭐ Исключения"
    if low in ("ru", "рф", "россия", "🇷🇺 рф"):
        return "🇷🇺 РФ"
    if low in ("by", "рб", "беларусь", "белоруссия", "🇧🇾 рб"):
        return "🇧🇾 РБ"
    if low in ("az", "аз", "азербайджан", "🇦🇿 аз"):
        return "🇦🇿 АЗ"
    if low in ("vps", "proxy-az", "proxy az"):
        return "VPS"
    if low in ("vpn-auto", "vpn авто"):
        return "VPN Авто"
    if low in ("direct", "напрямую"):
        return "DIRECT"
    if low in ("reject", "block", "блокировка"):
        return "REJECT"
    return TARGET_ALIASES.get(low, GROUP_ALIASES.get(low, normalize_route_tag(t)))


def cmd_rule(args):
    import uuid as uuid_mod
    st = load_config_state()
    prof = get_active_profile(st)
    rules = list(prof.get("rules") or [])
    rcmd = args.rule_cmd or "list"
    if rcmd == "list":
        if getattr(args, "json", False):
            out = [{**r, "enabled": r.get("enabled", True) is not False} for r in rules if isinstance(r, dict)]
            print(json.dumps(out, ensure_ascii=False, indent=2))
        elif not rules:
            print(tr("Пользовательских правил нет.", "No custom rules."))
        else:
            for idx, r in enumerate(rules, 1):
                note_s = f" ({r.get('note')})" if r.get("note") else ""
                off_s = tr("  [выкл]", "  [off]") if r.get("enabled") is False else ""
                print(f"  #{idx:2d}  {r.get('matchType', ''):14}  {r.get('value', ''):28} -> {r.get('target', '')}{note_s}{off_s}")
        return 0

    if rcmd == "add":
        mt = str(args.match_type).strip().upper()
        allowed_mt = ("DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "DOMAIN-REGEX", "IP-CIDR", "PROCESS-NAME")
        if mt not in allowed_mt:
            print(f"{err_tag()} Allowed match types: {', '.join(allowed_mt)}", file=sys.stderr)
            return 1
        entry = {
            "id": str(uuid_mod.uuid4()).upper(),
            "matchType": mt,
            "value": str(args.value).strip(),
            "target": _resolve_rule_target(args.target),
            "note": str(args.note or "").strip(),
            "enabled": True,
        }
        rules.insert(0, entry)
        prof["rules"] = rules
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Rule added: {entry['matchType']} {entry['value']} -> {entry['target']}")
        return 0

    if rcmd == "edit":
        idx = int(args.index) - 1
        if idx < 0 or idx >= len(rules):
            print(f"{err_tag()} Rule #{args.index} out of range (1..{len(rules)})", file=sys.stderr)
            return 1
        cur = dict(rules[idx])
        if args.match_type:
            mt = str(args.match_type).strip().upper()
            allowed_mt = ("DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "DOMAIN-REGEX", "IP-CIDR", "PROCESS-NAME")
            if mt not in allowed_mt:
                print(f"{err_tag()} Allowed match types: {', '.join(allowed_mt)}", file=sys.stderr)
                return 1
            cur["matchType"] = mt
        if args.value:
            cur["value"] = str(args.value).strip()
        if args.target:
            cur["target"] = _resolve_rule_target(args.target)
        if args.note is not None:
            cur["note"] = str(args.note).strip()
        rules[idx] = cur
        prof["rules"] = rules
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Rule #{args.index} updated: {cur.get('matchType')} {cur.get('value')} -> {cur.get('target')}")
        return 0

    if rcmd in ("enable", "disable"):
        idx = int(args.index) - 1
        if idx < 0 or idx >= len(rules):
            print(f"{err_tag()} Rule #{args.index} out of range (1..{len(rules)})", file=sys.stderr)
            return 1
        cur = dict(rules[idx])
        cur["enabled"] = (rcmd == "enable")
        rules[idx] = cur
        prof["rules"] = rules
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        state_lbl = "enabled" if cur["enabled"] else "disabled"
        print(f"[OK] Rule #{args.index} {state_lbl}: {cur.get('value')}")
        return 0

    if rcmd == "remove":
        idx = int(args.index) - 1
        if idx < 0 or idx >= len(rules):
            print(f"{err_tag()} Rule #{args.index} out of range (1..{len(rules)})", file=sys.stderr)
            return 1
        removed = rules.pop(idx)
        prof["rules"] = rules
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Rule removed: {removed.get('value')}")
        return 0
    return 1


def cmd_game(args):
    import uuid as uuid_mod
    st = load_config_state()
    prof = get_active_profile(st)
    games = list(prof.get("games") or [])
    gcmd = args.game_cmd or "list"
    if gcmd == "list":
        if getattr(args, "json", False):
            out = [{**g, "enabled": g.get("enabled", True) is not False} for g in games if isinstance(g, dict)]
            print(json.dumps(out, ensure_ascii=False, indent=2))
        elif not games:
            print(tr("Список игр пуст.", "No games configured."))
        else:
            for idx, g in enumerate(games, 1):
                off_s = tr("  [выкл]", "  [off]") if g.get("enabled") is False else ""
                print(f"  #{idx:2d}  {g.get('name', ''):22}  {', '.join(g.get('domains') or [])}{off_s}")
        return 0

    if gcmd == "add":
        doms = [d.strip() for d in str(args.domains).split(",") if d.strip()]
        entry = {"id": str(uuid_mod.uuid4()).upper(), "name": str(args.name).strip(), "domains": doms, "enabled": True}
        games.append(entry)
        prof["games"] = games
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Game added: {entry['name']} ({len(doms)} domains)")
        return 0

    if gcmd == "edit":
        q = str(args.target).strip().lower()
        idx = next(
            (i for i, g in enumerate(games)
             if str(i + 1) == q or str(g.get("name") or "").strip().lower() == q),
            None,
        )
        if idx is None:
            print(f"{err_tag()} Game not found: {args.target}", file=sys.stderr)
            return 1
        if args.name:
            games[idx]["name"] = str(args.name).strip()
        if args.domains:
            games[idx]["domains"] = [d.strip() for d in str(args.domains).split(",") if d.strip()]
        prof["games"] = games
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Game updated: {games[idx]['name']}")
        return 0

    if gcmd in ("enable", "disable"):
        q = str(args.target).strip().lower()
        idx = next(
            (i for i, g in enumerate(games)
             if str(i + 1) == q or str(g.get("name") or "").strip().lower() == q),
            None,
        )
        if idx is None:
            print(f"{err_tag()} Game not found: {args.target}", file=sys.stderr)
            return 1
        games[idx]["enabled"] = (gcmd == "enable")
        prof["games"] = games
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        state_lbl = "enabled" if games[idx]["enabled"] else "disabled"
        print(f"[OK] Game {state_lbl}: {games[idx]['name']}")
        return 0

    if gcmd == "remove":
        q = str(args.target).strip().lower()
        keep = [g for i, g in enumerate(games, 1) if str(i) != q and str(g.get("name") or "").strip().lower() != q]
        if len(keep) == len(games):
            print(f"{err_tag()} Game not found: {args.target}", file=sys.stderr)
            return 1
        prof["games"] = keep
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Game removed: {args.target}")
        return 0
    return 1


def _find_profile(profiles, query):
    q = str(query or "").strip()
    if not q:
        return None
    ql = q.lower()
    for p in profiles:
        if isinstance(p, dict) and str(p.get("id") or "").strip().lower() == ql:
            return p
    for p in profiles:
        if isinstance(p, dict) and str(p.get("name") or "").strip().lower() == ql:
            return p
    if q.isdigit():
        idx = int(q) - 1
        if 0 <= idx < len(profiles) and isinstance(profiles[idx], dict):
            return profiles[idx]
    return None


def _route_options_for_profile(mode, has_hy2=True, dirs=None, forbid_direct=False, vps_cc="DE", direction_code=None):
    dirs = dirs or []
    opts = []
    if mode == "dual":
        opts.extend(["VPN Авто → VPS", "VPN Ручной → VPS"])
    if mode != "vpn_only":
        opts.append("VPS")
        if has_hy2:
            opts.append("VPS (Hysteria2)")
    if mode != "vps_only":
        opts.extend(["VPN Авто", "VPN Игры Авто"])
        vpn_auto_tags = {"RU": "VPN РФ Авто", "BY": "VPN РБ Авто", "AZ": "VPN АЗ Авто"}
        for dc in dirs:
            if dc in vpn_auto_tags:
                opts.append(vpn_auto_tags[dc])
        opts.extend(["VPN Ручной", "VPN Игры"])
        vpn_tags = {"RU": "VPN РФ", "BY": "VPN РБ", "AZ": "VPN АЗ"}
        for dc in dirs:
            if dc in vpn_tags:
                opts.append(vpn_tags[dc])
    if direction_code and forbid_direct:
        vps_matches = (mode != "vpn_only") and (str(vps_cc or "").upper() == direction_code.upper())
        if not vps_matches and not opts:
            return ["VPN Авто"]
        return opts or ["DIRECT"]
    if not forbid_direct:
        opts.append("DIRECT")
    return opts or ["DIRECT"]


def _import_profile_settings(src, dst, state, rt):
    import uuid as uuid_mod
    dst_mode = str(dst.get("routingMode") or "dual")
    has_vps = bool(state.get("serverIp") and (rt.get("uuid") or state.get("uuid")) and (rt.get("publicKey") or state.get("publicKey")))
    has_hy2 = has_vps and bool(rt.get("hy2Password") or state.get("hy2Password"))
    vps_cc = str(state.get("vpsCountryCode") or "DE").upper()

    raw_dirs = [str(x or "").strip().upper() for x in (src.get("enabledDirections") or [])]
    norm_dirs = []
    for d in raw_dirs:
        if d in SUPPORTED_DIRECTIONS and d not in norm_dirs:
            norm_dirs.append(d)
    dst["enabledDirections"] = norm_dirs
    forbid_map = dict(src.get("forbidDirectByDirection") or {"RU": True, "BY": True, "AZ": True})
    dst["forbidDirectByDirection"] = forbid_map

    def _clamp(raw_val, dir_code=None):
        norm = normalize_route_tag(raw_val)
        forbid = bool(forbid_map.get(dir_code, True)) if dir_code else False
        avail = _route_options_for_profile(
            dst_mode, has_hy2=has_hy2, dirs=norm_dirs, forbid_direct=forbid, vps_cc=vps_cc, direction_code=dir_code
        )
        if norm in avail:
            return norm
        if dst_mode == "vpn_only" and "VPS" in norm:
            vpn_auto_tags = {"RU": "VPN РФ Авто", "BY": "VPN РБ Авто", "AZ": "VPN АЗ Авто"}
            vpn_tags = {"RU": "VPN РФ", "BY": "VPN РБ", "AZ": "VPN АЗ"}
            if dir_code and vpn_auto_tags.get(dir_code) in avail:
                return vpn_auto_tags[dir_code]
            if dir_code and vpn_tags.get(dir_code) in avail:
                return vpn_tags[dir_code]
            return "VPN Авто" if "VPN Авто" in avail else avail[0]
        if dst_mode == "vps_only" and norm.startswith("VPN "):
            return "VPS" if "VPS" in avail else avail[0]
        return avail[0]

    src_defs = src.get("defaults") if isinstance(src.get("defaults"), dict) else {}
    raw_tor_def = normalize_route_tag(str(src_defs.get("torrents") or DEFAULT_ROUTES["torrents"]))
    if dst_mode == "vps_only":
        clamped_tor = "DIRECT" if raw_tor_def == "DIRECT" else "REJECT"
    else:
        clamped_tor = raw_tor_def if raw_tor_def in ("VPN Торренты Авто", "VPN Торренты", "REJECT", "DIRECT") else "VPN Торренты Авто"
    dst["defaults"] = {
        "world": _clamp(src_defs.get("world") or DEFAULT_ROUTES["world"]),
        "ru": _clamp(src_defs.get("ru") or DEFAULT_ROUTES["ru"], "RU"),
        "by": _clamp(src_defs.get("by") or DEFAULT_ROUTES["by"], "BY"),
        "az": _clamp(src_defs.get("az") or DEFAULT_ROUTES["az"], "AZ"),
        "games": _clamp(src_defs.get("games") or DEFAULT_ROUTES["games"]),
        "push": _clamp(src_defs.get("push") or DEFAULT_ROUTES["push"]),
        "torrents": clamped_tor,
        "exceptions": _clamp(src_defs.get("exceptions") or DEFAULT_ROUTES["exceptions"]),
    }

    dst["games"] = copy.deepcopy(src.get("games") or _make_default_games())

    dir_by_cat = {"🇷🇺 РФ": "RU", "🇧🇾 РБ": "BY", "🇦🇿 АЗ": "AZ"}
    cloned_rules = []
    for r in (src.get("rules") or []):
        if not isinstance(r, dict):
            continue
        nr = copy.deepcopy(r)
        nr["id"] = str(uuid_mod.uuid4()).upper()
        tgt = normalize_route_tag(nr.get("target") or "")
        if tgt not in ("REJECT", "DIRECT", "⭐ Исключения"):
            if tgt in dir_by_cat and dir_by_cat[tgt] not in norm_dirs:
                tgt = "⭐ Исключения"
            elif dst_mode == "vpn_only" and tgt == "VPS":
                tgt = "VPN Авто"
            elif dst_mode == "vps_only" and tgt == "VPN Авто":
                tgt = "VPS"
        nr["target"] = tgt
        cloned_rules.append(nr)
    dst["rules"] = cloned_rules

    for bk, dflt in (("autoFallback", True), ("vpnFallbackToVps", True), ("strictVpsIpLock", True), ("lanBypass", True)):
        dst[bk] = bool(src.get(bk, dflt))


def cmd_profile(args):
    st = load_config_state()
    rt = load_runtime_secrets()
    pcmd = args.profile_cmd or "list"
    as_json = bool(getattr(args, "json", False))

    if pcmd == "list":
        profs = st.get("profiles") if isinstance(st.get("profiles"), list) else []
        if not profs:
            profs = [get_active_profile(st)]
        act_id = str(st.get("activeProfileId") or "").strip().lower()
        items = []
        for idx, p in enumerate(profs, 1):
            if not isinstance(p, dict):
                continue
            pid = str(p.get("id") or "")
            is_act = (pid.lower() == act_id) if act_id else (idx == 1)
            items.append({
                "index": idx,
                "id": pid,
                "name": str(p.get("name") or "Основной"),
                "active": is_act,
                "routingMode": str(p.get("routingMode") or "dual"),
                "enabledDirections": [str(x).upper() for x in (p.get("enabledDirections") or [])],
                "lanBypass": bool(p.get("lanBypass", True)),
                "rulesCount": len(p.get("rules") or []),
                "gamesCount": len(p.get("games") or []),
            })
        if as_json:
            print(json.dumps({"activeProfileId": str(st.get("activeProfileId") or (items[0]["id"] if items else "")), "profiles": items}, ensure_ascii=False, indent=2))
            return 0
        for it in items:
            mark = "*" if it["active"] else " "
            dirs = ",".join(it["enabledDirections"]) or "NONE"
            print(f" {mark} #{it['index']:2d}  {it['name']:18}  mode={it['routingMode']:8}  dirs={dirs:8}  rules={it['rulesCount']}  id={it['id']}")
        return 0

    rt_before = copy.deepcopy(rt)
    _ensure_v2_state(st, rt)
    if load_runtime_secrets() != rt_before:
        _sync_vault_from_runtime()
    profiles = st["profiles"]

    if pcmd == "use":
        target = _find_profile(profiles, args.target)
        if not target:
            print(f"{err_tag()} {tr('Профиль не найден:', 'Profile not found:')} {args.target}", file=sys.stderr)
            return 1
        st["activeProfileId"] = target["id"]
        st["selectedProfileId"] = target["id"]
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "activeProfileId": target["id"], "name": target["name"]}, ensure_ascii=False))
        else:
            print(f"[OK] {tr('Активный профиль:', 'Active profile:')} {target['name']} ({target['id']})")
        return 0

    if pcmd == "create":
        raw_name = str(args.name or "").strip()
        if raw_name:
            final_name = raw_name
        elif st.get("autoGenerateProfileName", True):
            final_name = _suggest_short_profile_name(profiles)
        else:
            final_name = f"{tr('Профиль', 'Profile')} {len(profiles) + 1}"
        mode = str(getattr(args, "mode", None) or "dual").strip().lower()
        if mode not in ("dual", "vps_only", "vpn_only"):
            print(f"{err_tag()} Allowed modes: dual, vps_only, vpn_only", file=sys.stderr)
            return 1
        new_prof = _make_default_profile(name=final_name, mode=mode)
        new_tok = str(new_prof.pop("remoteSubToken", "") or "").strip()
        src_name = getattr(args, "source", "") or ""
        if src_name:
            src = _find_profile(profiles, src_name)
            if not src:
                print(f"{err_tag()} {tr('Исходный профиль не найден:', 'Source profile not found:')} {src_name}", file=sys.stderr)
                return 1
            _import_profile_settings(src, new_prof, st, rt)
        profiles.append(new_prof)
        if new_tok:
            tok_map = dict(rt.get("remoteSubTokensByProfileId")) if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
            tok_map[new_prof["id"]] = new_tok
            rt["remoteSubTokensByProfileId"] = tok_map
            save_runtime_secrets(rt)
            _sync_vault_from_runtime()
        st["selectedProfileId"] = new_prof["id"]
        use_now = bool(getattr(args, "use", False))
        if use_now:
            st["activeProfileId"] = new_prof["id"]
        save_config_state(st)
        if use_now:
            apply_script = resolve_apply_script()
            if apply_script.exists():
                subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "id": new_prof["id"], "name": new_prof["name"], "routingMode": new_prof["routingMode"], "active": use_now}, ensure_ascii=False))
        else:
            print(f"[OK] {tr('Профиль создан:', 'Profile created:')} {new_prof['name']} ({new_prof['routingMode']}, id={new_prof['id']})")
        return 0

    if pcmd == "delete":
        if len(profiles) <= 1:
            print(f"{err_tag()} {tr('Нельзя удалить единственный профиль (должен остаться минимум 1).', 'Cannot delete the only profile (at least 1 profile required).')}", file=sys.stderr)
            return 1
        target = _find_profile(profiles, args.target)
        if not target:
            print(f"{err_tag()} {tr('Профиль не найден:', 'Profile not found:')} {args.target}", file=sys.stderr)
            return 1
        del_id = str(target.get("id") or "")
        st["profiles"] = [p for p in profiles if str(p.get("id") or "") != del_id]
        was_active = str(st.get("activeProfileId") or "").lower() == del_id.lower()
        if was_active:
            st["activeProfileId"] = st["profiles"][0]["id"]
        if str(st.get("selectedProfileId") or "").lower() == del_id.lower():
            st["selectedProfileId"] = st["activeProfileId"]
        tok_map = dict(rt.get("remoteSubTokensByProfileId")) if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
        if del_id in tok_map:
            tok_map.pop(del_id, None)
            rt["remoteSubTokensByProfileId"] = tok_map
            save_runtime_secrets(rt)
            _sync_vault_from_runtime()
        save_config_state(st)
        if was_active:
            apply_script = resolve_apply_script()
            if apply_script.exists():
                subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        vps_revoked = None
        has_vps_cfg = bool(
            str(st.get("serverIp") or "").strip()
            and str(rt.get("uuid") or st.get("uuid") or "").strip()
            and str(rt.get("publicKey") or st.get("publicKey") or "").strip()
            and _vps_resolved_ssh_target(st)
        )
        if (not _IS_SANDBOXED) and has_vps_cfg:
            vps_revoked, _ = _push_subgen_state_to_vps(st, rt=rt)
        post_app_notification()
        if as_json:
            payload = {"ok": True, "deletedId": del_id, "activeProfileId": st["activeProfileId"]}
            if vps_revoked is not None:
                payload["vpsSynced"] = bool(vps_revoked)
            print(json.dumps(payload, ensure_ascii=False))
        else:
            print(f"[OK] {tr('Профиль удалён:', 'Profile deleted:')} {target.get('name')} ({del_id})")
        return 0

    if pcmd == "import":
        src = _find_profile(profiles, args.from_name)
        if not src:
            print(f"{err_tag()} {tr('Исходный профиль не найден:', 'Source profile not found:')} {args.from_name}", file=sys.stderr)
            return 1
        dst = get_active_profile(st)
        if str(src.get("id") or "").lower() == str(dst.get("id") or "").lower():
            print(f"{err_tag()} {tr('Нельзя импортировать профиль сам в себя.', 'Cannot import a profile into itself.')}", file=sys.stderr)
            return 1
        _import_profile_settings(src, dst, st, rt)
        save_config_state(st)
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "from": src.get("name"), "into": dst.get("name")}, ensure_ascii=False))
        else:
            print(f"[OK] {tr('Настройки импортированы из', 'Settings imported from')} '{src.get('name')}' -> '{dst.get('name')}'")
        return 0

    if pcmd == "rename":
        target = _find_profile(profiles, args.target)
        if not target:
            print(f"{err_tag()} {tr('Профиль не найден:', 'Profile not found:')} {args.target}", file=sys.stderr)
            return 1
        new_name = str(args.new_name or "").strip()
        if not new_name:
            print(f"{err_tag()} {tr('Имя профиля не может быть пустым.', 'Profile name cannot be empty.')}", file=sys.stderr)
            return 1
        old_name = str(target.get("name") or "")
        target["name"] = new_name
        save_config_state(st)
        if str(target.get("id") or "").lower() == str(st.get("activeProfileId") or "").lower():
            apply_script = resolve_apply_script()
            if apply_script.exists():
                subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "id": target.get("id"), "oldName": old_name, "name": new_name}, ensure_ascii=False))
        else:
            print(f"[OK] {old_name} -> {new_name}")
        return 0

    if pcmd == "subs":
        prof_q = str(getattr(args, "profile", "") or "").strip()
        target = _find_profile(profiles, prof_q) if prof_q else get_active_profile(st)
        if not target:
            print(f"{err_tag()} {tr('Профиль не найден:', 'Profile not found:')} {prof_q}", file=sys.stderr)
            return 1
        subs_list = [s for s in (st.get("subscriptions") or []) if isinstance(s, dict)]
        enabled_global = [s for s in subs_list if s.get("enabled", True) is not False]
        enabled_global_ids = {str(s.get("id") or "") for s in enabled_global}
        sub_action = getattr(args, "subs_action", None) or "list"
        if sub_action == "list":
            cur_ids = [str(x) for x in (target.get("enabledSubscriptionIds") or [])]
            linked_ids = set(cur_ids) if cur_ids else enabled_global_ids
            items = [
                {
                    "index": idx,
                    "id": str(s.get("id") or ""),
                    "name": str(s.get("name") or "VPN"),
                    "globalEnabled": s.get("enabled", True) is not False,
                    "linked": (str(s.get("id") or "") in linked_ids) and (s.get("enabled", True) is not False),
                }
                for idx, s in enumerate(subs_list, 1)
            ]
            if as_json:
                print(json.dumps({"ok": True, "profile": target.get("name"), "profileId": target.get("id"), "allLinked": len(cur_ids) == 0, "subscriptions": items}, ensure_ascii=False, indent=2))
            else:
                print(f"{target.get('name')}:")
                for it in items:
                    mark = "*" if it["linked"] else ("-" if it["globalEnabled"] else "off")
                    print(f"  [{mark:3}] #{it['index']:2d}  {it['name']} ({it['id']})")
            return 0

        if sub_action == "set":
            raw_sel = str(getattr(args, "targets", "") or "").strip()
            if not raw_sel:
                print(f"{err_tag()} {tr('Укажи подписки через запятую или all', 'Specify subscriptions CSV or all')}", file=sys.stderr)
                return 1
            if raw_sel.lower() == "all":
                target["enabledSubscriptionIds"] = []
            else:
                tokens = [x.strip() for x in raw_sel.split(",") if x.strip()]
                picked_ids = []
                for tok in tokens:
                    idx = _find_subscription(subs_list, tok)
                    if idx < 0:
                        print(f"{err_tag()} {tr('Подписка не найдена:', 'Subscription not found:')} {tok}", file=sys.stderr)
                        return 1
                    sid = str(subs_list[idx].get("id") or "")
                    if sid and sid not in picked_ids:
                        picked_ids.append(sid)
                active_picked = [sid for sid in picked_ids if sid in enabled_global_ids]
                if not active_picked and enabled_global_ids:
                    print(f"{err_tag()} {tr('В профиле должна остаться минимум 1 активная подписка', 'At least 1 globally enabled subscription must remain linked')}", file=sys.stderr)
                    return 1
                if enabled_global_ids and set(active_picked).issuperset(enabled_global_ids):
                    target["enabledSubscriptionIds"] = []
                else:
                    target["enabledSubscriptionIds"] = picked_ids
            save_config_state(st)
            if str(target.get("id") or "").lower() == str(st.get("activeProfileId") or "").lower():
                apply_script = resolve_apply_script()
                if apply_script.exists():
                    subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
            post_app_notification()
            res_ids = [str(x) for x in (target.get("enabledSubscriptionIds") or [])]
            if as_json:
                print(json.dumps({"ok": True, "profile": target.get("name"), "enabledSubscriptionIds": res_ids, "allLinked": len(res_ids) == 0}, ensure_ascii=False))
            else:
                print(f"[OK] {target.get('name')} subs -> {'ALL' if not res_ids else ','.join(res_ids)}")
            return 0

    return 1


def _browser_pref_dict(bid, eng, eff_home):
    if eng == "Gecko" or _IS_SANDBOXED:
        gp = eff_home / "Library/Preferences" / f"{bid}.plist"
        if gp.exists():
            try:
                with open(gp, "rb") as fh:
                    d = plistlib.load(fh)
                return d if isinstance(d, dict) else {}
            except Exception:
                return {}
        return {}
    if eng == "Chromium" and shutil.which("defaults"):
        r = subprocess.run(["defaults", "export", bid, "-"], text=True, capture_output=True, timeout=4)
        if r.returncode == 0 and r.stdout:
            try:
                d = plistlib.loads(r.stdout.encode("utf-8"))
                return d if isinstance(d, dict) else {}
            except Exception:
                return {}
    return {}


def _write_browser_plist_prefs(bid, eff_home, mutator):
    gp = eff_home / "Library/Preferences" / f"{bid}.plist"
    gp.parent.mkdir(parents=True, exist_ok=True)
    d = {}
    if gp.exists():
        try:
            with open(gp, "rb") as fh:
                loaded = plistlib.load(fh)
            if isinstance(loaded, dict):
                d = loaded
        except Exception:
            d = {}
    mutator(d)
    if d:
        raw = plistlib.dumps(d, fmt=plistlib.FMT_XML)
        tmp = gp.with_name(f".{gp.name}.{os.getpid()}.tmp")
        tmp.write_bytes(raw)
        os.replace(tmp, gp)
    elif gp.exists():
        gp.unlink(missing_ok=True)


def _chromium_pref_ok(prefs_dict):
    def _val(k):
        v = prefs_dict.get(k)
        if isinstance(v, bool):
            return "1" if v else "0"
        return "" if v is None else str(v).strip().lower()

    checks = (
        ("DnsOverHttpsMode", ("off",)),
        ("DefaultGeolocationSetting", ("2",)),
        ("BlockThirdPartyCookies", ("1", "true")),
        ("WebRtcIPHandling", ("disable_non_proxied_udp", "default_public_interface_only")),
        ("QuicAllowed", ("0", "false")),
    )
    return all(_val(k) in wants for k, wants in checks)


def _gecko_pref_ok(prefs_dict):
    return (
        bool(prefs_dict.get("EnterprisePoliciesEnabled"))
        and (prefs_dict.get("DNSOverHTTPS") or {}).get("Enabled") is False
        and ((prefs_dict.get("Preferences") or {}).get("network.http.http3.enabled") or {}).get("Value") is False
    )


def _chromium_ext_state(sp, ext_id):
    if not sp:
        return "missing"
    base = pathlib.Path(sp)
    if base.is_dir():
        try:
            for item in base.iterdir():
                if item.is_dir() and (item / "Extensions" / ext_id).exists():
                    return "installed"
        except OSError:
            pass
    if (base / "External Extensions" / f"{ext_id}.json").exists():
        return "queued"
    return "missing"


def _inspect_browsers_status():
    eff_home = _effective_user_home()
    roots = [eff_home / "Applications"] if _IS_SANDBOXED else None
    raw_list = _detect_installed_browsers(app_roots=roots, home_dir=eff_home)
    items = []
    rtc_strict = True
    for br in raw_list:
        bid = str(br.get("id") or "")
        eng = str(br.get("engine") or "")
        sp = br.get("support_path")
        prefs = _browser_pref_dict(bid, eng, eff_home)
        if eng == "Chromium":
            configured = _chromium_pref_ok(prefs)
            if configured and str(prefs.get("WebRtcIPHandling") or "").strip().lower() == "default_public_interface_only":
                rtc_strict = False
            exts = {
                "tz": _chromium_ext_state(sp, EXT_TIMEZONE),
                "rtc": _chromium_ext_state(sp, EXT_WEBRTC),
            }
            if not bid.lower().startswith("com.brave."):
                exts["ub"] = _chromium_ext_state(sp, EXT_UBLOCK_LITE)
        else:
            configured = _gecko_pref_ok(prefs)
            if configured and (((prefs.get("Preferences") or {}).get("media.peerconnection.enabled") or {}).get("Value") is True):
                rtc_strict = False
            ubo = ((prefs.get("ExtensionSettings") or {}).get("uBlock0@raymondhill.net") or {})
            mode_g = str(ubo.get("installation_mode") or "")
            exts = {"ub": "installed" if mode_g in ("normal_installed", "force_installed") else "missing"}
        items.append({
            "id": bid,
            "name": str(br.get("name") or bid),
            "engine": eng,
            "configured": bool(configured),
            "extensions": exts,
        })
    return items, rtc_strict


def _select_browsers(items, query):
    q = str(query or "").strip()
    if not q or q.lower() == "all":
        return list(items)
    ql = q.lower()
    exact = [b for b in items if b["id"].lower() == ql or b["name"].lower() == ql]
    if exact:
        return exact
    if q.isdigit():
        idx = int(q) - 1
        if 0 <= idx < len(items):
            return [items[idx]]
    return [b for b in items if ql in b["id"].lower() or ql in b["name"].lower()]


def cmd_browser(args):
    bcmd = getattr(args, "browser_cmd", None) or "list"
    as_json = bool(getattr(args, "json", False))
    eff_home = _effective_user_home()
    items, rtc_strict = _inspect_browsers_status()

    if bcmd == "list":
        payload = {"ok": True, "sandboxed": _IS_SANDBOXED, "webrtcProtection": rtc_strict, "browsers": items}
        if as_json:
            print(json.dumps(payload, ensure_ascii=False, indent=2))
        elif not items:
            print(tr("Сторонние Chromium/Gecko браузеры не найдены", "No third-party Chromium/Gecko browsers found"))
        else:
            for idx, b in enumerate(items, 1):
                st_lbl = tr("политики вкл", "policies on") if b["configured"] else tr("политики выкл", "policies off")
                ext_txt = ", ".join(f"{k}={v}" for k, v in (b.get("extensions") or {}).items())
                print(f"  #{idx:2d}  {b['name']:20} ({b['engine']}, {b['id']})  {st_lbl}" + (f" · {ext_txt}" if ext_txt else ""))
        return 0

    if bcmd == "policy":
        enable = str(args.state).strip().lower() == "on"
        targets = _select_browsers(items, args.target)
        if not targets:
            print(f"{err_tag()} {tr('Браузер не найден:', 'Browser not found:')} {args.target}", file=sys.stderr)
            return 1
        rtc_val = "disable_non_proxied_udp" if rtc_strict else "default_public_interface_only"
        touched = []
        for b in targets:
            bid, eng = b["id"], b["engine"]
            if eng == "Chromium":
                if _IS_SANDBOXED:
                    def _mut_cr(d, en=enable, rv=rtc_val):
                        keys = ("DnsOverHttpsMode", "DefaultGeolocationSetting", "BlockThirdPartyCookies", "WebRtcIPHandling", "QuicAllowed")
                        if en:
                            d["DnsOverHttpsMode"] = "off"
                            d["DefaultGeolocationSetting"] = 2
                            d["BlockThirdPartyCookies"] = True
                            d["WebRtcIPHandling"] = rv
                            d["QuicAllowed"] = False
                        else:
                            for k in keys:
                                d.pop(k, None)
                    _write_browser_plist_prefs(bid, eff_home, _mut_cr)
                elif shutil.which("defaults"):
                    if enable:
                        subprocess.run(["defaults", "write", bid, "DnsOverHttpsMode", "-string", "off"], check=False)
                        subprocess.run(["defaults", "write", bid, "DefaultGeolocationSetting", "-int", "2"], check=False)
                        subprocess.run(["defaults", "write", bid, "BlockThirdPartyCookies", "-bool", "true"], check=False)
                        subprocess.run(["defaults", "write", bid, "WebRtcIPHandling", "-string", rtc_val], check=False)
                        subprocess.run(["defaults", "write", bid, "QuicAllowed", "-bool", "false"], check=False)
                    else:
                        for k in ("DnsOverHttpsMode", "DefaultGeolocationSetting", "BlockThirdPartyCookies", "WebRtcIPHandling", "QuicAllowed"):
                            subprocess.run(["defaults", "delete", bid, k], capture_output=True, check=False)
            else:
                def _mut_gk(d, en=enable, rs=rtc_strict):
                    if en:
                        d["EnterprisePoliciesEnabled"] = True
                        d["DNSOverHTTPS"] = {"Enabled": False}
                        d["Permissions"] = {"Location": {"BlockNewRequests": True}}
                        pr = dict(d.get("Preferences") or {})
                        pr["network.trr.mode"] = {"Value": 5, "Status": "default"}
                        pr["network.http.http3.enabled"] = {"Value": False, "Status": "default"}
                        pr["media.peerconnection.enabled"] = {"Value": not rs, "Status": "default"}
                        pr["media.peerconnection.ice.proxy_only_if_behind_proxy"] = {"Value": True, "Status": "default"}
                        pr["geo.enabled"] = {"Value": False, "Status": "default"}
                        d["Preferences"] = pr
                    else:
                        for k in ("DNSOverHTTPS", "Permissions", "Preferences"):
                            d.pop(k, None)
                        if "ExtensionSettings" not in d:
                            d.pop("EnterprisePoliciesEnabled", None)
                _write_browser_plist_prefs(bid, eff_home, _mut_gk)
            touched.append(bid)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "action": "policy", "enabled": enable, "browsers": touched}, ensure_ascii=False))
        else:
            print(f"[OK] Browser policies {'ON' if enable else 'OFF'}: {', '.join(touched)}")
        return 0

    if bcmd == "webrtc":
        enable = str(args.state).strip().lower() == "on"
        configured_targets = [b for b in items if b["configured"]]
        if not configured_targets:
            print(f"{err_tag()} {tr('Сначала включи политики хотя бы для одного браузера', 'Enable policies for at least one browser first')}", file=sys.stderr)
            return 1
        rtc_val = "disable_non_proxied_udp" if enable else "default_public_interface_only"
        touched = []
        for b in configured_targets:
            bid, eng = b["id"], b["engine"]
            if eng == "Chromium":
                if _IS_SANDBOXED:
                    _write_browser_plist_prefs(bid, eff_home, lambda d, rv=rtc_val: d.__setitem__("WebRtcIPHandling", rv))
                elif shutil.which("defaults"):
                    subprocess.run(["defaults", "write", bid, "WebRtcIPHandling", "-string", rtc_val], check=False)
            else:
                def _mut_rtc(d, en=enable):
                    pr = dict(d.get("Preferences") or {})
                    pr["media.peerconnection.enabled"] = {"Value": not en, "Status": "default"}
                    pr["media.peerconnection.ice.proxy_only_if_behind_proxy"] = {"Value": True, "Status": "default"}
                    d["Preferences"] = pr
                _write_browser_plist_prefs(bid, eff_home, _mut_rtc)
            touched.append(bid)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "action": "webrtc", "enabled": enable, "browsers": touched}, ensure_ascii=False))
        else:
            print(f"[OK] WebRTC protection {'ON' if enable else 'OFF'}: {', '.join(touched)}")
        return 0

    if bcmd == "ext":
        ext_arg = str(args.ext).strip().lower()
        install = str(args.action).strip().lower() == "install"
        ext_keys = ["tz", "ub", "rtc"] if ext_arg == "all" else [ext_arg]
        ext_id_map = {"tz": EXT_TIMEZONE, "ub": EXT_UBLOCK_LITE, "rtc": EXT_WEBRTC}
        raw_list = _detect_installed_browsers(app_roots=[eff_home / "Applications"] if _IS_SANDBOXED else None, home_dir=eff_home)
        raw_by_id = {str(x.get("id") or ""): x for x in raw_list}
        targets = _select_browsers(items, args.target)
        if not targets:
            print(f"{err_tag()} {tr('Браузер не найден:', 'Browser not found:')} {args.target}", file=sys.stderr)
            return 1
        touched = []
        for b in targets:
            bid, eng = b["id"], b["engine"]
            sp = str((raw_by_id.get(bid) or {}).get("support_path") or "").strip()
            for ek in ext_keys:
                eid = ext_id_map[ek]
                if eng == "Chromium":
                    if not sp or (ek == "ub" and bid.lower().startswith("com.brave.")):
                        continue
                    ext_dir = pathlib.Path(sp) / "External Extensions"
                    jp = ext_dir / f"{eid}.json"
                    if install:
                        if _chromium_ext_state(sp, eid) == "missing":
                            ext_dir.mkdir(parents=True, exist_ok=True)
                            jp.write_text('{"external_update_url":"https://clients2.google.com/service/update2/crx"}\n', encoding="utf-8")
                            touched.append(f"{bid}:{ek}")
                    elif jp.exists():
                        jp.unlink(missing_ok=True)
                        touched.append(f"{bid}:{ek}")
                elif eng == "Gecko" and ek == "ub":
                    def _mut_ext(d, inst=install):
                        ex = dict(d.get("ExtensionSettings") or {})
                        if inst:
                            d["EnterprisePoliciesEnabled"] = True
                            ex["uBlock0@raymondhill.net"] = {
                                "installation_mode": "normal_installed",
                                "install_url": "https://addons.mozilla.org/firefox/downloads/latest/ublock-origin/latest.xpi",
                                "private_browsing": True,
                            }
                            d["ExtensionSettings"] = ex
                        else:
                            ex.pop("uBlock0@raymondhill.net", None)
                            if ex:
                                d["ExtensionSettings"] = ex
                            else:
                                d.pop("ExtensionSettings", None)
                            if "DNSOverHTTPS" not in d and "Preferences" not in d:
                                d.pop("EnterprisePoliciesEnabled", None)
                    _write_browser_plist_prefs(bid, eff_home, _mut_ext)
                    touched.append(f"{bid}:ub")
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "action": "ext", "install": install, "touched": touched}, ensure_ascii=False))
        else:
            print(f"[OK] Extensions {'installed' if install else 'removed'}: {', '.join(touched) or 'none'}")
        return 0

    return 1


def cmd_mcp_manage(args):
    mcmd = getattr(args, "mcp_cmd", None)
    as_json = bool(getattr(args, "json", False))
    if not mcmd:
        if args.lang:
            os.environ["SHYTOKRYTO_LANG"] = args.lang
        for _cand_dir in (str(_HERE), str(SUPPORT_DIR)):
            if os.path.isdir(_cand_dir) and _cand_dir not in sys.path:
                sys.path.insert(0, _cand_dir)
        import shytokryto_mcp
        return shytokryto_mcp.serve_stdio()

    if mcmd == "clients":
        info = _inspect_cli_and_mcp()
        if as_json:
            print(json.dumps({"ok": True, **info}, ensure_ascii=False, indent=2))
        else:
            print(f"CLI: {'OK' if info['cliInstalled'] else 'MISSING'} ({info['launcherPath']}) | PATH: {'OK' if info['pathConfigured'] else 'MISSING'}")
            for c in info["clients"]:
                st_c = "connected" if c["connected"] else ("detected" if c["detected"] else "not detected")
                print(f"  {c['id']:14} {c['name']:16} [{st_c}]  {c['configPath']}")
        return 0

    if mcmd in ("connect", "disconnect"):
        connect = (mcmd == "connect")
        if not connect and str(args.client or "").strip().lower() == "all":
            info = _disconnect_all_mcp_clients()
            post_app_notification()
            if as_json:
                print(json.dumps({"ok": True, "action": "disconnect", "client": "all", **info}, ensure_ascii=False, indent=2))
            else:
                print("[OK] MCP -> all clients disconnected")
            return 0
        if connect:
            cm_cur = _inspect_cli_and_mcp()
            if not cm_cur.get("cliInstalled"):
                _install_cli_launcher_and_path(anchor_file=__file__)
        try:
            info = _configure_mcp_client(args.client, connect=connect)
        except Exception as exc:
            print(f"{err_tag()} {exc}", file=sys.stderr)
            return 1
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "action": mcmd, "client": args.client, **info}, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] MCP {args.client} -> {'connected' if connect else 'disconnected'}")
        return 0

    return 1


def cmd_docs(args):
    dcmd = getattr(args, "docs_cmd", None) or "list"
    lang = str(getattr(args, "lang", "") or CLI_LANG or "ru").strip().lower()
    if lang not in ("ru", "en"):
        lang = "ru"
    as_json = bool(getattr(args, "json", False))

    if dcmd == "list":
        guides = _docs_list(lang=lang, anchor_file=__file__)
        if as_json:
            print(json.dumps({"ok": True, "lang": lang, "guides": guides}, ensure_ascii=False, indent=2))
        elif not guides:
            print(tr("Встроенная справка не найдена.", "Built-in guides directory not found."))
        else:
            for g in guides:
                print(f"  {g['num'] or '--':>2}  {g['id']:32}  {g['title']}")
        return 0 if guides else 1

    if dcmd == "read":
        try:
            doc = _docs_read(args.page, lang=lang, anchor_file=__file__)
        except Exception as exc:
            print(f"{err_tag()} {exc}", file=sys.stderr)
            return 1
        if as_json:
            print(json.dumps({"ok": True, **doc}, ensure_ascii=False, indent=2))
        else:
            print(doc["content"])
        return 0

    if dcmd == "search":
        try:
            hits = _docs_search(args.query, lang=lang, anchor_file=__file__, limit=getattr(args, "limit", 20))
        except Exception as exc:
            print(f"{err_tag()} {exc}", file=sys.stderr)
            return 1
        if as_json:
            print(json.dumps({"ok": True, "lang": lang, "query": args.query, "hits": hits}, ensure_ascii=False, indent=2))
        elif not hits:
            print(tr("Совпадений в справке не найдено.", "No matches in guides."))
        else:
            for h in hits:
                print(f"  [{h['page']}:{h['line']}] {h['snippet']}")
        return 0

    return 1


_UI_SECTION_ALIASES = {
    "routes": "routes",
    "route": "routes",
    "rules": "rules",
    "rule": "rules",
    "games": "rules",
    "setup": "setup",
    "qr": "setup",
    "install": "setup",
    "devices": "setup",
    "profileparams": "profileParams",
    "profile_params": "profileParams",
    "params": "profileParams",
    "parameters": "profileParams",
    "subscriptions": "subscriptions",
    "subscription": "subscriptions",
    "subs": "subscriptions",
    "sub": "subscriptions",
    "vps": "vps",
    "server": "vps",
    "diagnostics": "diagnostics",
    "diag": "diagnostics",
    "browsers": "browsers",
    "browser": "browsers",
    "settings": "settings",
    "setting": "settings",
    "prefs": "settings",
    "docs": "docs",
    "doc": "docs",
    "help": "docs",
    "guides": "docs",
}

_UI_RULES_TAB_ALIASES = {
    "games": "games",
    "game": "games",
    "otherrules": "otherRules",
    "other_rules": "otherRules",
    "other": "otherRules",
    "countries": "countries",
    "country": "countries",
    "direct": "direct",
    "reject": "reject",
    "block": "reject",
    "system": "system",
    "push": "push",
}


def cmd_ui(args):
    ucmd = getattr(args, "ui_cmd", None) or "state"
    as_json = bool(getattr(args, "json", False))
    ui_state_p = SUPPORT_DIR / "ui_state.json"

    def _read_ui_state_payload():
        app_alive = False
        if not _IS_SANDBOXED:
            try:
                app_alive = subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode == 0
            except Exception:
                app_alive = False
        st = load_config_state()
        prof = get_active_profile(st)
        base = {
            "ok": True,
            "available": False,
            "appRunning": app_alive,
            "windowVisible": False,
            "activeProfileId": str(prof.get("id") or ""),
            "activeProfileName": str(prof.get("name") or ""),
        }
        if not ui_state_p.exists():
            return base
        try:
            snap = json.loads(ui_state_p.read_text(encoding="utf-8"))
            if isinstance(snap, dict):
                snap = dict(snap)
                if not _IS_SANDBOXED and not app_alive:
                    snap["appRunning"] = False
                    snap["windowVisible"] = False
                snap["ok"] = True
                snap["available"] = True
                return snap
        except Exception:
            pass
        return base

    if ucmd == "state":
        payload = _read_ui_state_payload()
        if as_json:
            print(json.dumps(payload, ensure_ascii=False, indent=2))
        elif not payload.get("available"):
            print(tr("Снимок состояния окна пока недоступен (открой shytokryto.app).", "Window UI state snapshot unavailable yet (open shytokryto.app)."))
        else:
            sec = payload.get("sectionTitleRu" if CLI_LANG == "ru" else "sectionTitleEn") or payload.get("section")
            vis_s = tr("открыто", "visible") if payload.get("windowVisible") else tr("свёрнуто", "hidden")
            print(f"[OK] shytokryto.app ({vis_s}) · {sec} ({payload.get('section')}) · {payload.get('selectedProfileName')}")
        return 0

    if ucmd == "open":
        raw_sec = str(getattr(args, "section", "") or "").strip()
        sec_norm = ""
        if raw_sec:
            sec_norm = _UI_SECTION_ALIASES.get(raw_sec.lower(), "")
            if not sec_norm:
                print(f"{err_tag()} Unknown section '{raw_sec}'. Allowed: routes, rules, setup, profileParams, subscriptions, vps, diagnostics, browsers, settings, docs", file=sys.stderr)
                return 1

        raw_rtab = str(getattr(args, "rules_tab", "") or "").strip()
        rtab_norm = ""
        if raw_rtab:
            rtab_norm = _UI_RULES_TAB_ALIASES.get(raw_rtab.lower(), "")
            if not rtab_norm:
                print(f"{err_tag()} Unknown rules tab '{raw_rtab}'. Allowed: games, otherRules, countries, direct, reject, system, push", file=sys.stderr)
                return 1
            if not sec_norm:
                sec_norm = "rules"

        raw_doc = str(getattr(args, "doc", "") or "").strip()
        if raw_doc:
            if ".." in raw_doc or "/" in raw_doc or "\\" in raw_doc or "\x00" in raw_doc:
                print(f"{err_tag()} Invalid doc identifier: {raw_doc}", file=sys.stderr)
                return 1
            if raw_doc.isdigit():
                raw_doc = f"{int(raw_doc):02d}"
            if not sec_norm:
                sec_norm = "docs"

        if not sec_norm:
            sec_norm = "routes"

        req_payload = {
            "ts": float(time.time()),
            "section": sec_norm,
            "dismissOnboarding": not bool(getattr(args, "keep_onboarding", False)),
        }
        if rtab_norm:
            req_payload["rulesTab"] = rtab_norm
        if raw_doc:
            req_payload["docsPage"] = raw_doc
        raw_prof = str(getattr(args, "profile", "") or "").strip()
        if raw_prof:
            req_payload["profile"] = raw_prof

        nav_req_p = SUPPORT_DIR / "ui_nav_request.json"
        _atomic_write_json(nav_req_p, req_payload, indent=2, sort_keys=True, mode=0o600)

        prev_mtime = ui_state_p.stat().st_mtime if ui_state_p.exists() else 0.0
        if not _IS_SANDBOXED:
            app_alive = subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode == 0
            if app_alive:
                post_app_notification("local.shytokryto.navigate")
            else:
                for cand in (
                    pathlib.Path("/Applications/shytokryto.app"),
                    pathlib.Path.home() / "Applications/shytokryto.app",
                ):
                    if cand.exists():
                        subprocess.run(["open", "-a", str(cand)], capture_output=True, check=False)
                        break
            deadline = time.monotonic() + 0.45
            while time.monotonic() < deadline:
                if ui_state_p.exists():
                    try:
                        cur_mt = ui_state_p.stat().st_mtime
                        cur_s = json.loads(ui_state_p.read_text(encoding="utf-8"))
                        if cur_mt > prev_mtime and cur_s.get("section") == sec_norm and cur_s.get("windowVisible"):
                            break
                    except Exception:
                        pass
                time.sleep(0.05)

        cur_state = _read_ui_state_payload()
        out_p = {"ok": True, "requested": req_payload, "ui": cur_state}
        if as_json:
            print(json.dumps(out_p, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] UI -> {sec_norm}")
        return 0

    return 1


_DISCOVER_SHARED_CDNS = frozenset({
    "amazonaws.com", "s3.amazonaws.com", "cloudfront.net", "cloudflare.com",
    "cloudflare.net", "akamai.net", "akamaiedge.net", "akamaized.net",
    "edgesuite.net", "fastly.net", "googleapis.com", "gstatic.com",
    "google.com", "apple.com", "icloud.com", "microsoft.com",
    "azureedge.net", "msecnd.net", "github.com", "githubusercontent.com",
    "byteoversea.com",
})

_DISCOVER_CDN_ALLOW = {
    "github": {"github.com", "githubusercontent.com"},
    "google": {"google.com", "googleapis.com", "gstatic.com"},
    "apple": {"apple.com", "icloud.com"},
    "microsoft": {"microsoft.com", "azureedge.net", "msecnd.net"},
    "aws": {"amazonaws.com", "s3.amazonaws.com", "cloudfront.net"},
    "amazon": {"amazonaws.com", "s3.amazonaws.com", "cloudfront.net"},
    "cloudflare": {"cloudflare.com", "cloudflare.net"},
}

_DISCOVER_ALIASES = {
    "chatgpt": "openai",
    "gpt": "openai",
    "sora": "openai",
    "claude": "anthropic",
    "genshin": "mihoyo",
    "hsr": "mihoyo",
    "zzz": "mihoyo",
    "honkai": "mihoyo",
    "valorant": "riot",
    "lol": "riot",
    "leagueoflegends": "riot",
    "riotgames": "riot",
    "battlenet": "blizzard",
    "battle.net": "blizzard",
    "wow": "blizzard",
    "overwatch": "blizzard",
    "diablo": "blizzard",
    "hearthstone": "blizzard",
    "tbank": "tinkoff",
    "t-bank": "tinkoff",
    "sberbank": "sber",
    "origin": "ea",
    "apex": "ea",
    "tg": "telegram",
    "wa": "whatsapp",
    "yt": "youtube",
    "gosuslugi": "category-gov-ru",
    "kp": "kinopoisk",
    "wb": "wildberries",
    "epic": "epicgames",
    "brawlstars": "supercell",
}

_CURATED_V2FLY_CATALOG = (
    "anthropic", "blizzard", "category-ai-!cn", "category-gov-ru", "cursor",
    "discord", "ea", "epicgames", "figma", "github", "google", "instagram",
    "kinopoisk", "microsoft", "mihoyo", "miro", "netflix", "notion", "openai",
    "ozon", "riot", "roblox", "sber", "spotify", "steam", "supercell",
    "telegram", "tinkoff", "vk", "whatsapp", "wildberries", "xai", "yandex",
    "youtube", "zoom",
)

_MULTI_PART_TLDS = frozenset({
    "co.uk", "org.uk", "gov.uk", "ac.uk", "com.au", "net.au", "org.au",
    "co.jp", "ne.jp", "or.jp", "com.br", "com.tr", "co.kr", "com.cn",
    "net.cn", "org.cn", "com.tw", "org.ru", "net.ru", "msk.ru", "spb.ru",
})


def _extract_root_domain(host):
    h = str(host or "").strip().lower().rstrip(".")
    if not h or h == "localhost" or ":" in h:
        return ""
    if re.fullmatch(r"\d{1,3}(?:\.\d{1,3}){3}", h):
        return ""
    parts = [p for p in h.split(".") if p]
    if len(parts) < 2:
        return ""
    tail2 = ".".join(parts[-2:])
    if len(parts) >= 3 and tail2 in _MULTI_PART_TLDS:
        return ".".join(parts[-3:])
    return tail2


def _is_shared_cdn(dom, slug=""):
    d = str(dom or "").strip().lower().rstrip(".")
    if not d:
        return False
    allowed = _DISCOVER_CDN_ALLOW.get(slug, set())
    if d in allowed:
        return False
    return any(d == c or d.endswith("." + c) for c in _DISCOVER_SHARED_CDNS)


def _private_redact_hosts(state, rt):
    hosts = set()
    for k in ("serverIp", "serverName", "savedCustomSniDomain"):
        v = str((state or {}).get(k) or "").strip().lower()
        if v:
            hosts.add(v)
    urls = [str((rt or {}).get("vpnSubUrl") or "").strip()]
    sub_map = (rt or {}).get("subUrlsById")
    if isinstance(sub_map, dict):
        urls.extend(str(v).strip() for v in sub_map.values() if v)
    for s in ((state or {}).get("subscriptions") or []):
        if isinstance(s, dict) and s.get("url"):
            urls.append(str(s["url"]).strip())
    for u in urls:
        if not u:
            continue
        try:
            hn = str(urllib.parse.urlsplit(u).hostname or "").strip().lower()
            if hn:
                hosts.add(hn)
        except Exception:
            pass
    return hosts


def _load_v2fly_catalog(offline=False):
    cache_p = SUPPORT_DIR / "v2fly_index_cache.json"
    cached_list = []
    cached_ts = 0
    if cache_p.exists():
        try:
            cd = json.loads(cache_p.read_text(encoding="utf-8"))
            if isinstance(cd, dict) and isinstance(cd.get("services"), list):
                cached_list = [str(x).strip().lower() for x in cd["services"] if str(x).strip()]
                cached_ts = int(cd.get("updatedAt") or 0)
        except Exception:
            pass
    now_ts = int(time.time())
    if (not offline) and (not _IS_SANDBOXED) and (not cached_list or (now_ts - cached_ts) > 604800):
        try:
            req = urllib.request.Request(
                "https://api.github.com/repos/v2fly/domain-list-community/git/trees/master?recursive=1",
                headers={"User-Agent": f"shytokryto/{CLI_VERSION}"},
            )
            with urllib.request.urlopen(req, timeout=6.0) as resp:
                tree_doc = json.loads(resp.read().decode("utf-8", errors="ignore"))
            names = sorted(
                {
                    str(it.get("path") or "")[5:].lower()
                    for it in (tree_doc.get("tree") or [])
                    if isinstance(it, dict)
                    and it.get("type") == "blob"
                    and str(it.get("path") or "").startswith("data/")
                    and re.fullmatch(r"[a-z0-9-]+", str(it.get("path") or "")[5:].lower())
                }
            )
            if names:
                cached_list = names
                _atomic_write_json(cache_p, {"updatedAt": now_ts, "services": names}, indent=2, sort_keys=True, mode=0o600)
                return cached_list, "github-tree"
        except Exception:
            pass
    if cached_list:
        return cached_list, "cache"
    return list(_CURATED_V2FLY_CATALOG), "curated"


def _fetch_v2fly_data_file(slug):
    if not re.fullmatch(r"[a-z0-9-]+", slug or ""):
        return None
    urls = (
        f"https://raw.githubusercontent.com/v2fly/domain-list-community/master/data/{slug}",
        f"https://cdn.jsdelivr.net/gh/v2fly/domain-list-community@master/data/{slug}",
    )
    for url in urls:
        try:
            req = urllib.request.Request(url, headers={"User-Agent": f"shytokryto/{CLI_VERSION}"})
            with urllib.request.urlopen(req, timeout=6.0) as resp:
                if getattr(resp, "status", 200) == 200:
                    return resp.read().decode("utf-8", errors="ignore")
        except Exception:
            continue
    return None


def _parse_v2fly_data(slug, depth=0, seen=None):
    if seen is None:
        seen = set()
    if slug in seen or depth > 1:
        return [], [], []
    seen.add(slug)
    raw = _fetch_v2fly_data_file(slug)
    if raw is None:
        return [], [], []
    suffixes, fulls, keywords = [], [], []
    for line in raw.splitlines():
        s = line.split("#", 1)[0].strip()
        if not s:
            continue
        parts = s.split()
        head = parts[0]
        attrs = {p.lower() for p in parts[1:]}
        if "@ads" in attrs:
            continue
        if head.startswith("include:"):
            child = head.split(":", 1)[1].strip().lower()
            if child and re.fullmatch(r"[a-z0-9-]+", child):
                cs, cf, ck = _parse_v2fly_data(child, depth=depth + 1, seen=seen)
                suffixes.extend(cs)
                fulls.extend(cf)
                keywords.extend(ck)
        elif head.startswith("regexp:"):
            continue
        elif head.startswith("full:"):
            d = head.split(":", 1)[1].strip().lower().rstrip(".")
            if d:
                fulls.append(d)
        elif head.startswith("keyword:"):
            kw = head.split(":", 1)[1].strip().lower()
            if kw:
                keywords.append(kw)
        elif head.startswith("domain:"):
            d = head.split(":", 1)[1].strip().lower().rstrip(".")
            if d:
                suffixes.append(d)
        elif ":" not in head:
            d = head.strip().lower().rstrip(".")
            if d:
                suffixes.append(d)
    return suffixes, fulls, keywords


def cmd_discover(args):
    dcmd = getattr(args, "discover_cmd", None) or "lookup"
    as_json = bool(getattr(args, "json", False))
    limit = max(1, min(int(getattr(args, "limit", 50) or 50), 200))

    if dcmd == "connections":
        watch_sec = max(0, min(int(getattr(args, "watch", 0) or 0), 10))
        filt = str(getattr(args, "filter", "") or "").strip().lower()
        st = load_config_state()
        rt = load_runtime_secrets()
        priv_hosts = _private_redact_hosts(st, rt)

        samples = {}
        suggested_roots = []
        seen_roots = set()
        processes = []
        seen_procs = set()
        for i in range(watch_sec + 1):
            if i > 0:
                time.sleep(1.0)
            try:
                _, data = api_req("GET", "/connections", timeout=3.0)
            except Exception as e:
                print(f"{err_tag()} {tr('API ядра (9090) недоступен:', 'Core API (9090) unreachable:')} {e}", file=sys.stderr)
                return 1
            for c in ((data or {}).get("connections") or []):
                if not isinstance(c, dict):
                    continue
                md = c.get("metadata") or {}
                raw_host = str(md.get("host") or md.get("sniffHost") or "").strip()
                dest_ip = str(md.get("destinationIP") or "").strip()
                proc = str(md.get("process") or "").strip()
                proc_path = str(md.get("processPath") or "").strip()
                net = str(md.get("network") or "").lower()
                port = str(md.get("destinationPort") or "").strip()
                rule = str(c.get("rule") or "").strip()
                chains = [str(x) for x in (c.get("chains") or []) if str(x).strip()]
                chain_top = chains[-1] if chains else ""

                is_priv = (
                    raw_host.lower() in priv_hosts
                    or dest_ip.lower() in priv_hosts
                )
                shown_host = "[REDACTED_PRIVATE_HOST]" if is_priv else (raw_host or dest_ip)
                hay = " ".join((shown_host, proc, proc_path, rule, chain_top, net, port)).lower()
                if filt and filt not in hay:
                    continue

                root_dom = "" if is_priv else _extract_root_domain(raw_host)
                key = (shown_host, proc, net, port, rule)
                rec = samples.get(key)
                if rec is None:
                    samples[key] = {
                        "host": shown_host,
                        "rootDomain": root_dom,
                        "process": proc,
                        "network": net,
                        "ports": [port] if port else [],
                        "rule": rule,
                        "chain": chain_top,
                    }
                elif port and port not in rec["ports"] and len(rec["ports"]) < 10:
                    rec["ports"].append(port)

                if root_dom and root_dom not in seen_roots and not _is_shared_cdn(root_dom):
                    seen_roots.add(root_dom)
                    suggested_roots.append(root_dom)
                if proc and proc not in seen_procs:
                    seen_procs.add(proc)
                    processes.append(proc)

        conns_out = list(samples.values())[:limit]
        payload = {
            "ok": True,
            "filter": filt,
            "watchSec": watch_sec,
            "totalCaptured": len(samples),
            "connections": conns_out,
            "suggestedRootDomains": suggested_roots[:limit],
            "processes": processes[:limit],
        }
        if as_json:
            print(json.dumps(payload, ensure_ascii=False, indent=2))
        elif not conns_out:
            print(tr("Активных совпадений в /connections не найдено.", "No matching active connections found."))
        else:
            for item in conns_out:
                ports_s = ",".join(item["ports"]) or "*"
                print(f"  {item['host'] or '-':32}  {item['network']}/{ports_s:<5}  proc={item['process'] or '-':18}  chain={item['chain']}")
        return 0

    if dcmd == "lookup":
        raw_q = str(args.query or "").strip()
        ql = raw_q.lower()
        slug = _DISCOVER_ALIASES.get(ql, re.sub(r"[^a-z0-9-]+", "-", ql).strip("-"))
        offline = bool(getattr(args, "offline", False))

        st = load_config_state()
        prof = get_active_profile(st)
        raw_suffixes = []
        raw_fulls = []
        raw_keywords = []
        local_presets = []
        sources = []

        for g in DEFAULT_GAMES:
            gname = str(g.get("name") or "")
            if ql in gname.lower() or slug == re.sub(r"[^a-z0-9]+", "", gname.lower()):
                local_presets.append(gname)
                raw_suffixes.extend(g.get("domains") or [])
                sources.append(f"preset:{gname}")

        existing_rules = []
        for r in (prof.get("rules") or []):
            if not isinstance(r, dict):
                continue
            val = str(r.get("value") or "")
            note = str(r.get("note") or "")
            if ql in val.lower() or ql in note.lower() or (slug and slug in val.lower()):
                existing_rules.append({
                    "matchType": str(r.get("matchType") or ""),
                    "value": val,
                    "target": str(r.get("target") or ""),
                })

        if (not offline) and (not _IS_SANDBOXED) and slug:
            vs, vf, vk = _parse_v2fly_data(slug)
            if vs or vf or vk:
                raw_suffixes.extend(vs)
                raw_fulls.extend(vf)
                raw_keywords.extend(vk)
                sources.append(f"v2fly:{slug}")

        dedup_sfx, skipped_cdn = [], []
        seen_s, seen_cdn = set(), set()
        for d in raw_suffixes:
            dl = str(d).strip().lower().rstrip(".")
            if not dl:
                continue
            if _is_shared_cdn(dl, slug=slug):
                if dl not in seen_cdn:
                    seen_cdn.add(dl)
                    skipped_cdn.append(dl)
                continue
            if dl not in seen_s:
                seen_s.add(dl)
                dedup_sfx.append(dl)

        dedup_full = list(dict.fromkeys(str(x).strip().lower().rstrip(".") for x in raw_fulls if str(x).strip()))
        dedup_kw = list(dict.fromkeys(str(x).strip().lower() for x in raw_keywords if str(x).strip()))
        payload = {
            "ok": True,
            "query": raw_q,
            "slug": slug,
            "domainSuffix": dedup_sfx[:limit],
            "domainFull": dedup_full[:limit],
            "domainKeyword": dedup_kw[:limit],
            "skippedSharedCdn": skipped_cdn[:limit],
            "localPresetMatches": local_presets,
            "existingRules": existing_rules,
            "sources": sources,
            "totalRules": len(dedup_sfx) + len(dedup_full) + len(dedup_kw),
        }
        if as_json:
            print(json.dumps(payload, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] {raw_q} (slug={slug}): {payload['totalRules']} rules ({len(dedup_sfx)} suffix, {len(dedup_full)} full, {len(skipped_cdn)} shared CDN skipped)")
            for d in payload["domainSuffix"][:15]:
                print(f"  DOMAIN-SUFFIX  {d}")
        return 0

    if dcmd == "search":
        raw_q = str(args.query or "").strip()
        ql = raw_q.lower()
        offline = bool(getattr(args, "offline", False))
        catalog, src = _load_v2fly_catalog(offline=offline)

        matches = []
        seen_ids = set()
        for g in DEFAULT_GAMES:
            gname = str(g.get("name") or "")
            doms = list(g.get("domains") or [])
            if ql in gname.lower() or any(ql in d.lower() for d in doms):
                seen_ids.add(("preset", gname.lower()))
                matches.append({"type": "preset", "slug": gname, "name": gname, "domainsCount": len(doms)})

        for alias_k, alias_target in sorted(_DISCOVER_ALIASES.items()):
            if ql in alias_k or ql in alias_target:
                key = ("v2fly", alias_target)
                if key not in seen_ids:
                    seen_ids.add(key)
                    matches.append({"type": "v2fly", "slug": alias_target, "alias": alias_k})

        for svc in catalog:
            if ql in svc and ("v2fly", svc) not in seen_ids:
                seen_ids.add(("v2fly", svc))
                matches.append({"type": "v2fly", "slug": svc})

        payload = {
            "ok": True,
            "query": raw_q,
            "catalogSize": len(catalog),
            "source": src,
            "matches": matches[:limit],
        }
        if as_json:
            print(json.dumps(payload, ensure_ascii=False, indent=2))
        else:
            for m in payload["matches"]:
                print(f"  [{m['type']:6}]  {m['slug']}")
        return 0

    return 1


def _find_subscription(subs, query):
    q = str(query or "").strip()
    if not q:
        return -1
    ql = q.lower()
    for i, s in enumerate(subs):
        if isinstance(s, dict) and str(s.get("id") or "").strip().lower() == ql:
            return i
    for i, s in enumerate(subs):
        if isinstance(s, dict) and str(s.get("name") or "").strip().lower() == ql:
            return i
    if q.isdigit():
        idx = int(q) - 1
        if 0 <= idx < len(subs):
            return idx
    return -1


def cmd_sub(args):
    import uuid as uuid_mod
    st = load_config_state()
    rt = load_runtime_secrets()
    scmd = args.sub_cmd or "list"
    as_json = bool(getattr(args, "json", False))

    if scmd == "list":
        subs = list(st.get("subscriptions") or [])
        sub_map = rt.get("subUrlsById") if isinstance(rt.get("subUrlsById"), dict) else {}
        ps_doc = {}
        ps_p = SUPPORT_DIR / "provider_status.json"
        if ps_p.exists():
            try:
                ps_doc = json.loads(ps_p.read_text(encoding="utf-8"))
            except Exception:
                ps_doc = {}
        ps_subs = ps_doc.get("subscriptions") if isinstance(ps_doc.get("subscriptions"), dict) else {}
        items = []
        for idx, s in enumerate(subs, 1):
            if not isinstance(s, dict):
                continue
            sid = str(s.get("id") or "")
            u = str(sub_map.get(sid) or s.get("url") or "").strip()
            if not u and len(subs) == 1:
                u = str(rt.get("vpnSubUrl") or st.get("vpnSubUrl") or "").strip()
            meta = ps_subs.get(sid) if isinstance(ps_subs.get(sid), dict) else (ps_doc if len(subs) == 1 else {})
            items.append({
                "index": idx,
                "id": sid,
                "name": str(s.get("name") or sid),
                "enabled": bool(s.get("enabled", True)),
                "hasUrl": bool(u),
                "nodeCount": int(meta.get("nodeCount") or 0),
                "skippedNodes": int(meta.get("skippedNodes") or 0),
                "skippedReasons": meta.get("skippedReasons") if isinstance(meta.get("skippedReasons"), dict) else {},
                "ok": meta.get("ok") if "ok" in meta else None,
                "usedCacheFallback": bool(meta.get("usedCacheFallback", False)),
                "expireAt": int(meta.get("expireAt") or 0),
                "updatedAt": int(meta.get("updatedAt") or 0),
            })
        if not items and str(rt.get("vpnSubUrl") or st.get("vpnSubUrl") or "").strip():
            items.append({
                "index": 1,
                "id": "legacy",
                "name": "VPN",
                "enabled": True,
                "hasUrl": True,
                "nodeCount": int(ps_doc.get("nodeCount") or 0),
                "skippedNodes": int(ps_doc.get("skippedNodes") or 0),
                "skippedReasons": ps_doc.get("skippedReasons") if isinstance(ps_doc.get("skippedReasons"), dict) else {},
                "ok": ps_doc.get("ok") if "ok" in ps_doc else None,
                "usedCacheFallback": bool(ps_doc.get("usedCacheFallback", False)),
                "expireAt": int(ps_doc.get("expireAt") or 0),
                "updatedAt": int(ps_doc.get("updatedAt") or 0),
            })
        if as_json:
            print(json.dumps(items, ensure_ascii=False, indent=2))
            return 0
        if not items:
            print(tr("Подписки VPN не добавлены.", "No VPN subscriptions configured."))
            return 0
        for it in items:
            state_s = tr("вкл", "on") if it["enabled"] else tr("выкл", "off")
            nodes_s = f"{it['nodeCount']} nodes" if it["nodeCount"] else "0 nodes"
            skip_s = f"  ({tr('пропуск', 'skip')}: {it['skippedNodes']})" if it["skippedNodes"] > 0 else ""
            print(f"  #{it['index']:2d}  [{state_s:3}]  {it['name']:20}  {nodes_s:10}  id={it['id']}{skip_s}")
        return 0

    if scmd == "add":
        raw_url = str(args.url or "").strip()
        parsed = urllib.parse.urlsplit(raw_url)
        if parsed.scheme.lower() not in ("http", "https") or not parsed.hostname:
            print(f"{err_tag()} {tr('Некорректная ссылка подписки (ожидается http:// или https://)', 'Invalid subscription URL (expected http:// or https://)')}", file=sys.stderr)
            return 1
        label = str(getattr(args, "name", "") or "").strip() or _friendly_sub_name(parsed.hostname)
        _ensure_v2_state(st, rt)
        sid = str(uuid_mod.uuid4()).upper()
        subs = list(st.get("subscriptions") or [])
        prev_enabled_ids = {
            str(s.get("id") or "").strip().upper()
            for s in subs
            if isinstance(s, dict) and s.get("enabled", True) is not False and str(s.get("id") or "").strip()
        }
        subs.append({"id": sid, "name": label, "enabled": True})
        st["subscriptions"] = subs
        if prev_enabled_ids:
            for p in (st.get("profiles") or []):
                if isinstance(p, dict) and isinstance(p.get("enabledSubscriptionIds"), list) and len(p["enabledSubscriptionIds"]) > 0:
                    p_ids = {str(x).strip().upper() for x in p["enabledSubscriptionIds"] if str(x).strip()}
                    if p_ids.issuperset(prev_enabled_ids):
                        p["enabledSubscriptionIds"] = []

        sub_map = dict(rt.get("subUrlsById")) if isinstance(rt.get("subUrlsById"), dict) else {}
        sub_map[sid] = raw_url
        rt["subUrlsById"] = sub_map
        if not str(rt.get("vpnSubUrl") or "").strip():
            rt["vpnSubUrl"] = raw_url
        save_runtime_secrets(rt)

        has_vps = bool(str(st.get("serverIp") or "").strip() and rt.get("uuid") and rt.get("publicKey"))
        prof = get_active_profile(st)
        if not has_vps and str(prof.get("routingMode") or "") != "vpn_only":
            prof["routingMode"] = "vpn_only"
        save_config_state(st)
        _sync_vault_from_runtime()

        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "id": sid, "name": label, "enabled": True}, ensure_ascii=False))
        else:
            print(f"[OK] {tr('Подписка добавлена:', 'Subscription added:')} {label} (id={sid})")
        return 0

    if scmd in ("remove", "enable", "disable"):
        _ensure_v2_state(st, rt)
        subs = list(st.get("subscriptions") or [])
        idx = _find_subscription(subs, args.target)
        if idx < 0:
            print(f"{err_tag()} {tr('Подписка не найдена:', 'Subscription not found:')} {args.target}", file=sys.stderr)
            return 1
        sid = str(subs[idx].get("id") or "")
        sname = str(subs[idx].get("name") or sid)

        if scmd == "remove":
            subs.pop(idx)
            st["subscriptions"] = subs
            for p in (st.get("profiles") or []):
                if isinstance(p, dict) and isinstance(p.get("enabledSubscriptionIds"), list):
                    p["enabledSubscriptionIds"] = [x for x in p["enabledSubscriptionIds"] if str(x).lower() != sid.lower()]
            sub_map = dict(rt.get("subUrlsById")) if isinstance(rt.get("subUrlsById"), dict) else {}
            for k in list(sub_map.keys()):
                if str(k).lower() == sid.lower():
                    sub_map.pop(k, None)
            rt["subUrlsById"] = sub_map
            first_u = ""
            for s in subs:
                if s.get("enabled", True) is not False:
                    cand = str(sub_map.get(str(s.get("id") or "")) or "").strip()
                    if cand:
                        first_u = cand
                        break
            if not first_u and sub_map:
                first_u = str(next(iter(sub_map.values())) or "")
            rt["vpnSubUrl"] = first_u
            save_runtime_secrets(rt)
            action_msg = tr("удалена", "removed")
        else:
            en = (scmd == "enable")
            subs[idx]["enabled"] = en
            st["subscriptions"] = subs
            action_msg = tr("включена", "enabled") if en else tr("отключена", "disabled")

        save_config_state(st)
        if scmd == "remove":
            _sync_vault_from_runtime()
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=as_json)
        post_app_notification()
        if as_json:
            print(json.dumps({"ok": True, "id": sid, "name": sname, "action": scmd}, ensure_ascii=False))
        else:
            print(f"[OK] {tr('Подписка', 'Subscription')} '{sname}' {action_msg}")
        return 0

    if scmd == "refresh":
        apply_script = resolve_apply_script()
        rc = 0
        if apply_script.exists():
            rc = subprocess.run([sys.executable, str(apply_script), "--refresh-sub", "--force-restart"], env=sub_env(), capture_output=as_json).returncode
        if str(st.get("coreEngine") or "mihomo") == "mihomo":
            _refresh_mihomo_providers(timeout=8.0)
        post_app_notification()
        ps_doc = {}
        ps_p = SUPPORT_DIR / "provider_status.json"
        if ps_p.exists():
            try:
                ps_doc = json.loads(ps_p.read_text(encoding="utf-8"))
            except Exception:
                ps_doc = {}
        if as_json:
            print(json.dumps({"ok": rc == 0, "status": ps_doc}, ensure_ascii=False, indent=2))
        else:
            cnt = int(ps_doc.get("nodeCount") or 0)
            print(f"[OK] {tr('Подписки обновлены:', 'Subscriptions refreshed:')} {cnt} nodes")
        return 0 if rc == 0 else rc

    return 1


def cmd_rules(args):
    rcmd = args.rules_cmd or "status"
    as_json = bool(getattr(args, "json", False))

    if rcmd == "sync":
        rs = resolve_rules_sync_script()
        if not rs.exists():
            print(f"{err_tag()} {tr('Скрипт rules_sync.py не найден:', 'rules_sync.py not found:')} {rs}", file=sys.stderr)
            return 1
        cmd = [sys.executable, str(rs)]
        if getattr(args, "force", False):
            cmd.append("--force")
        if getattr(args, "offline", False):
            cmd.append("--offline")
        res = subprocess.run(cmd, env=sub_env(), capture_output=as_json, text=as_json)
        post_app_notification()
        if as_json:
            st_p = SUPPORT_DIR / "rules_status.json"
            doc = {}
            if st_p.exists():
                try:
                    doc = json.loads(st_p.read_text(encoding="utf-8"))
                except Exception:
                    doc = {}
            print(json.dumps(doc or {"ok": res.returncode == 0}, ensure_ascii=False, indent=2))
        return res.returncode

    if rcmd == "status":
        st_p = SUPPORT_DIR / "rules_status.json"
        rules_dir = SUPPORT_DIR / "rules"
        doc = {}
        if st_p.exists():
            try:
                doc = json.loads(st_p.read_text(encoding="utf-8"))
            except Exception:
                doc = {}
        srs_files = sorted(p.name for p in rules_dir.glob("*.srs")) if rules_dir.exists() else []
        if not doc:
            doc = {"ok": bool(srs_files), "lastCheckedAt": 0, "lastUpdatedAt": 0, "rulesDir": str(rules_dir), "sets": {}}
        doc["srsCount"] = len(srs_files)
        if as_json:
            print(json.dumps(doc, ensure_ascii=False, indent=2))
            return 0
        chk_s = _fmt_ts(doc.get("lastCheckedAt")) or "—"
        upd_s = _fmt_ts(doc.get("lastUpdatedAt")) or "—"
        print(f"Rule-sets: {len(srs_files)} .srs | {tr('проверено', 'checked')}: {chk_s} | {tr('обновлено', 'updated')}: {upd_s}")
        for tag, meta in sorted((doc.get("sets") or {}).items()):
            if not isinstance(meta, dict):
                continue
            cnt = meta.get("count")
            cnt_s = f"{cnt} rules" if cnt is not None else f"{meta.get('bytes', 0)} B"
            src = meta.get("source") or "—"
            print(f"  {tag:16} {cnt_s:14} [{src}]")
        return 0

    return 1


def cmd_migrate(args):
    as_json = bool(getattr(args, "json", False))
    if not STATE_JSON.exists():
        res = {"ok": True, "migrated": False, "schemaVersion": 2, "reason": "no_config"}
        if as_json:
            print(json.dumps(res, ensure_ascii=False, indent=2))
        else:
            print("[OK] " + tr("Конфигурация отсутствует — миграция не требуется.", "No config_state.json found — nothing to migrate."))
        return 0

    raw_bytes = STATE_JSON.read_bytes()
    try:
        raw = json.loads(raw_bytes.decode("utf-8"))
    except Exception as exc:
        print(f"{err_tag()} Invalid JSON in config_state.json: {exc}", file=sys.stderr)
        return 1
    if not isinstance(raw, dict):
        print(f"{err_tag()} Invalid config_state.json root object", file=sys.stderr)
        return 1

    prev_ver = int(raw.get("schemaVersion") or 1)
    rt = load_runtime_secrets()

    def _has_legacy_tags(d_obj):
        if isinstance(d_obj.get("defaults"), dict):
            for v in d_obj["defaults"].values():
                if isinstance(v, str) and normalize_route_tag(v) != v:
                    return True
        if isinstance(d_obj.get("rules"), list):
            for r in d_obj["rules"]:
                if isinstance(r, dict) and isinstance(r.get("target"), str) and normalize_route_tag(r["target"]) != r["target"]:
                    return True
        return False

    needs_norm = (
        prev_ver < 2
        or not isinstance(raw.get("profiles"), list)
        or not raw.get("profiles")
        or any(k in raw for k in SECRET_CONFIG_KEYS)
        or any(isinstance(s, dict) and "url" in s for s in (raw.get("subscriptions") or []))
        or any(isinstance(p, dict) and "remoteSubToken" in p for p in (raw.get("profiles") or []))
        or _has_legacy_tags(raw)
        or any(_has_legacy_tags(p) for p in (raw.get("profiles") or []) if isinstance(p, dict))
    )

    backup_path = ""
    if needs_norm:
        BACKUPS_DIR.mkdir(parents=True, exist_ok=True)
        os.chmod(BACKUPS_DIR, 0o700)
        b_name = "pre-v2-migration.json" if (prev_ver < 2 and not (BACKUPS_DIR / "pre-v2-migration.json").exists()) else f"pre-migrate-{int(time.time())}.json"
        b_file = BACKUPS_DIR / b_name
        fd = os.open(str(b_file), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            os.write(fd, raw_bytes)
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
        backup_path = str(b_file)

    rt_before = copy.deepcopy(rt)
    changed = _ensure_v2_state(raw, rt)
    if changed or needs_norm:
        save_config_state(raw)
    rt_changed = load_runtime_secrets() != rt_before
    if changed or needs_norm or rt_changed:
        _sync_vault_from_runtime()

    apply_script = resolve_apply_script()
    applied_ok = False
    if apply_script.exists():
        r_app = subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=True)
        applied_ok = (r_app.returncode == 0)

    if changed or needs_norm or rt_changed:
        post_app_notification()

    out = {
        "ok": True,
        "migrated": bool(changed or needs_norm),
        "previousSchemaVersion": prev_ver,
        "schemaVersion": 2,
        "backupPath": backup_path,
        "applied": applied_ok,
    }
    if as_json:
        print(json.dumps(out, ensure_ascii=False, indent=2))
    else:
        if out["migrated"]:
            print(f"[OK] {tr('Миграция Schema v2 завершена', 'Schema v2 migration complete')} (v{prev_ver} -> v2)")
        else:
            print(f"[OK] {tr('Конфигурация уже соответствует Schema v2', 'Configuration already on Schema v2')}")
    return 0


def cmd_bg_check(args):
    as_json = bool(getattr(args, "json", False))
    force_run = bool(getattr(args, "force", False))
    now_ts = int(time.time())
    SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    bg_lock_path = SUPPORT_DIR / "bg_check.lock"
    bg_status_path = SUPPORT_DIR / "bg_check_status.json"
    bg_fd = os.open(str(bg_lock_path), os.O_CREAT | os.O_RDWR, 0o600)
    try:
        try:
            os.fchmod(bg_fd, 0o600)
        except Exception:
            pass
        try:
            fcntl.flock(bg_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            payload = {"ok": True, "checkedAt": now_ts, "skipped": "locked", "actions": {}}
            if as_json:
                print(json.dumps(payload, ensure_ascii=False, indent=2))
            return 0
        if not force_run and bg_status_path.exists():
            try:
                prev_bg = json.loads(bg_status_path.read_text(encoding="utf-8"))
                prev_ts = int(float(prev_bg.get("checkedAt") or 0))
                if prev_ts > 0 and (now_ts - prev_ts) < 300:
                    payload = {"ok": True, "checkedAt": now_ts, "skipped": "recent", "actions": {}}
                    if as_json:
                        print(json.dumps(payload, ensure_ascii=False, indent=2))
                    return 0
            except Exception:
                pass
        return _cmd_bg_check_locked(as_json, now_ts, bg_status_path)
    finally:
        try:
            fcntl.flock(bg_fd, fcntl.LOCK_UN)
        except Exception:
            pass
        os.close(bg_fd)


def _cmd_bg_check_locked(as_json, now_ts, bg_status_path):
    st = load_config_state()
    rt = load_runtime_secrets()
    prof = get_active_profile(st)
    actions = {}
    any_updated = False
    is_locked_net = (not _IS_SANDBOXED) and pathlib.Path("/var/run/shytokryto-killswitch.frozen").exists()

    # 1. Clean rule-sets auto sync
    try:
        rules_hours = int(st.get("rulesAutoSyncHours") if st.get("rulesAutoSyncHours") is not None else 6)
        if is_locked_net:
            actions["rules_sync"] = "skipped_locked"
        elif rules_hours > 0:
            rs_p = SUPPORT_DIR / "rules_status.json"
            last_rs = 0
            offline_only = False
            ru_src = ""
            if rs_p.exists():
                try:
                    rs_doc = json.loads(rs_p.read_text(encoding="utf-8"))
                    last_rs = int(float(rs_doc.get("lastCheckedAt") or 0))
                    offline_only = bool(rs_doc.get("offlineBootstrapOnly", False))
                    ru_src = str(((rs_doc.get("sets") or {}).get("ru-blocked") or {}).get("source") or "")
                except Exception:
                    last_rs = 0
            rules_dir = SUPPORT_DIR / "rules"
            srs_cnt = len(list(rules_dir.glob("*.srs"))) if rules_dir.exists() else 0
            mrs_cnt = len(list(rules_dir.glob("*.mrs"))) if rules_dir.exists() else 0
            yaml_cnt = len(list(rules_dir.glob("*.yaml"))) if rules_dir.exists() else 0
            bg_engine = str(st.get("coreEngine") or "mihomo").strip().lower()
            rules_cnt_ok = (srs_cnt >= 8) if bg_engine == "sing-box" else (mrs_cnt >= 8 or yaml_cnt >= 5)
            if last_rs <= 0 or not rules_cnt_ok or offline_only or ru_src != "remote" or (now_ts - last_rs) >= rules_hours * 3600:
                rs_script = resolve_rules_sync_script()
                if rs_script.exists():
                    rc = subprocess.run([sys.executable, str(rs_script)], env=sub_env(), capture_output=True, timeout=60).returncode
                    actions["rules_sync"] = "ok" if rc == 0 else "failed"
                    if rc == 0:
                        any_updated = True
                else:
                    actions["rules_sync"] = "missing"
            else:
                actions["rules_sync"] = "skipped"
        else:
            actions["rules_sync"] = "disabled"
    except Exception:
        actions["rules_sync"] = "failed"

    # 2. Subscription freshness check (refresh via apply.py --refresh-sub without changing on/off state)
    try:
        mode = str(prof.get("routingMode") or st.get("routingMode") or "dual")
        auto_sub = read_default_bool("shytokryto.autoRefreshSubEnabled", True)
        if is_locked_net:
            actions["sub_refresh"] = "skipped_locked"
        elif auto_sub and mode != "vps_only" and _has_vpn_configured(st, rt):
            ps_p = SUPPORT_DIR / "provider_status.json"
            prov_ts = 0
            if ps_p.exists():
                try:
                    ps_d = json.loads(ps_p.read_text(encoding="utf-8"))
                    prov_ts = int(float(ps_d.get("updatedAt") or ps_d.get("lastLiveSuccessAt") or 0))
                except Exception:
                    prov_ts = 0
            sub_cache_mtimes = []
            for sub in (st.get("subscriptions") or []):
                if not isinstance(sub, dict) or not sub.get("enabled", True):
                    continue
                sid = str(sub.get("id") or "").strip()
                if not sid:
                    continue
                cp = SUPPORT_DIR / f"provider_cache_{sid}.json"
                sub_cache_mtimes.append(int(cp.stat().st_mtime) if cp.exists() else 0)
            eff_ts = min([prov_ts] + sub_cache_mtimes) if (prov_ts > 0 and sub_cache_mtimes) else prov_ts
            if eff_ts <= 0 or (now_ts - eff_ts) >= 21600:
                apply_script = resolve_apply_script()
                if apply_script.exists():
                    rc = subprocess.run([sys.executable, str(apply_script), "--refresh-sub"], env=sub_env(), capture_output=True, timeout=60).returncode
                    actions["sub_refresh"] = "ok" if rc == 0 else "failed"
                    if rc == 0:
                        any_updated = True
                else:
                    actions["sub_refresh"] = "missing"
            else:
                actions["sub_refresh"] = "skipped"
        else:
            actions["sub_refresh"] = "skipped"
    except Exception:
        actions["sub_refresh"] = "failed"

    # 3. Core/LuLu dependency updates (>12h)
    try:
        dep_ts = _read_dep_updates_checked_at()
        if is_locked_net:
            actions["dep_updates"] = "skipped_locked"
        elif dep_ts <= 0 or (now_ts - dep_ts) >= 12 * 3600:
            _collect_dep_updates()
            actions["dep_updates"] = "ok"
            any_updated = True
        else:
            actions["dep_updates"] = "skipped"
    except Exception:
        actions["dep_updates"] = "failed"

    # 4. Silent SSH VPS health check (if configured & reachable)
    try:
        vps_ok = bool(str(st.get("serverIp") or "").strip() and (rt.get("uuid") or st.get("uuid")) and (rt.get("publicKey") or st.get("publicKey")))
        ssh_target = _vps_resolved_ssh_target(st)
        if is_locked_net:
            actions["vps_health"] = "skipped_locked"
        elif vps_ok and ssh_target:
            hp = SUPPORT_DIR / "vps_health.json"
            last_vps = 0
            if hp.exists():
                try:
                    hd = json.loads(hp.read_text(encoding="utf-8"))
                    if hd.get("serverKeyHash") == _vps_server_key_hash(st):
                        last_vps = int(float(hd.get("fetchedAt") or 0))
                except Exception:
                    last_vps = 0
            if last_vps <= 0 or (now_ts - last_vps) >= 1500:
                ssh_key = str(st.get("sshKeyPath") or "").strip()
                py_code = "import json\nres = {}\n" + _VPS_TELEMETRY_PY + "\n_collect_telemetry(res)\nprint(json.dumps(res))\n"
                b64 = base64.b64encode(py_code.encode("utf-8")).decode("ascii")
                r_ssh = _run_ssh_command(
                    ssh_target,
                    f"echo '{b64}' | base64 -d | python3",
                    ssh_key=ssh_key,
                    timeout=28,
                    connect_timeout=8,
                    extra_opts=("-o", "ServerAliveInterval=5"),
                )
                if r_ssh.returncode == 0 and "{" in (r_ssh.stdout or ""):
                    snap = json.loads(r_ssh.stdout[r_ssh.stdout.index("{"):])
                    _save_vps_health_snapshot(st, snap)
                    actions["vps_health"] = "ok"
                    any_updated = True
                elif r_ssh.returncode == 124:
                    actions["vps_health"] = "unreachable(timeout)"
                else:
                    actions["vps_health"] = f"unreachable(rc={r_ssh.returncode})"
            else:
                actions["vps_health"] = "skipped"
        else:
            actions["vps_health"] = "skipped"
    except subprocess.TimeoutExpired:
        actions["vps_health"] = "unreachable(timeout)"
    except Exception:
        actions["vps_health"] = "unreachable"

    # 5. App self-update check (app_update_status.json)
    try:
        app_hours = int(st.get("autoCheckAppUpdatesHours") if st.get("autoCheckAppUpdatesHours") is not None else 12)
        if is_locked_net:
            actions["app_update"] = "skipped_locked"
        elif app_hours > 0:
            ap_p = SUPPORT_DIR / "app_update_status.json"
            last_app = 0
            if ap_p.exists():
                try:
                    last_app = int(float(json.loads(ap_p.read_text(encoding="utf-8")).get("lastCheckedAt") or 0))
                except Exception:
                    last_app = 0
            if last_app <= 0 or (now_ts - last_app) >= app_hours * 3600:
                _check_app_update_status(st, rt)
                actions["app_update"] = "ok"
                any_updated = True
            else:
                actions["app_update"] = "skipped"
        else:
            actions["app_update"] = "disabled"
    except Exception:
        actions["app_update"] = "failed"

    # 6. Silent auto-heal (permissions, missing configs, desired tunnel wakeup, missing mobile profiles)
    try:
        healed_items = []
        _harden_permissions_and_agent(install_brew_lock=False, rebuild_configs=False)
        sb_c = SUPPORT_DIR / "sing-box.json"
        mh_c = SUPPORT_DIR / "mihomo.yaml"
        if (not sb_c.exists() or not mh_c.exists()) and (str(st.get("serverIp") or "").strip() or _has_vpn_configured(st, rt)):
            apply_script = resolve_apply_script()
            if apply_script.exists():
                subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=True)
                healed_items.append("rebuilt_configs")
                any_updated = True
        if not _IS_SANDBOXED and not detect_captive_remaining() and CORE_CTL_DIR.exists() and CORE_DESIRED.exists():
            try:
                with _desired_lock(exclusive=False):
                    cur_d = json.loads(CORE_DESIRED.read_text(encoding="utf-8"))
                if cur_d.get("enabled") and not detect_tun() and CORE_WAKEUP.exists():
                    fd = os.open(str(CORE_WAKEUP), os.O_WRONLY | os.O_NONBLOCK)
                    try:
                        os.write(fd, b"wake\n")
                        healed_items.append("wakeup_tunnel")
                    finally:
                        os.close(fd)
            except Exception:
                pass
        if not is_locked_net and str(st.get("serverIp") or "").strip():
            hp = SUPPORT_DIR / "vps_health.json"
            missing_rm = False
            if hp.exists():
                try:
                    missing_rm = bool(json.loads(hp.read_text(encoding="utf-8")).get("missingRemoteProfiles", False))
                except Exception:
                    missing_rm = False
            if missing_rm:
                ok_push, _ = _push_subgen_state_to_vps(st, rt=rt)
                if ok_push:
                    healed_items.append("vps_sync")
                    any_updated = True
        actions["auto_heal"] = ",".join(healed_items) if healed_items else "ok"
    except Exception:
        actions["auto_heal"] = "failed"

    try:
        _atomic_write_json(bg_status_path, {"checkedAt": now_ts, "actions": actions}, indent=2, sort_keys=True, mode=0o600)
    except Exception:
        pass

    if any_updated:
        post_app_notification()

    payload = {"ok": True, "checkedAt": now_ts, "actions": actions}
    if as_json:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        summary = ", ".join(f"{k}={v}" for k, v in actions.items())
        print(f"[OK] bg-check ({_fmt_ts(now_ts)}): {summary}")
    return 0


def _collect_backup_app_settings():
    cur = collect_settings()
    app_set = {
        "lang": str(cur.get("lang") or "ru"),
        "appearance": read_default_str("shytokryto.appearance", "system"),
        "presenceMode": read_default_str("shytokryto.presenceMode", "both"),
        "menubarTintMode": read_default_str("shytokryto.menubarTintMode", "alwaysColored"),
        "openWindowOnLaunch": "true" if cur.get("open-on-launch") else "false",
        "desktopNotificationLevel": str(cur.get("desktop-notifications") or "off"),
        "desktopNotifications": "true" if str(cur.get("desktop-notifications") or "off") != "off" else "false",
        "inAppToastLevel": str(cur.get("in-app-notifications") or "all"),
        "pingOnRoutesOpen": "true" if cur.get("tab-ping") else "false",
        "livePing": "true" if cur.get("live-ping") else "false",
        "livePingInterval": str(cur.get("live-ping-interval") or 60),
        "autoFallback": "true" if cur.get("auto-fallback", True) else "false",
        "vpnFallbackToVps": "true" if cur.get("vpn-fallback-vps", True) else "false",
        "proxyAzIpLock": "true" if cur.get("az-ip-lock", True) else "false",
        "autoRefreshSub": "true" if cur.get("auto-refresh-sub", True) else "false",
        "autoGenerateProfileName": "true" if cur.get("auto-generate-profile-name", True) else "false",
        "alwaysShowQrCodes": "true" if cur.get("always-show-qr", False) else "false",
    }
    return app_set


def cmd_backup(args):
    if not getattr(args, "backup_cmd", None):
        bp = build_parser()
        for act in bp._actions:
            if isinstance(act, argparse._SubParsersAction) and "backup" in act.choices:
                act.choices["backup"].print_help()
                return 0
        bp.print_help()
        return 0

    p = pathlib.Path(args.path).expanduser()
    app_bin = resolve_app_binary()
    raw_pw = getattr(args, "password", None)
    if raw_pw is None:
        raw_pw = os.environ.get("SHYTOKRYTO_BACKUP_PASS") or ""
    pw = str(raw_pw).strip()

    if args.backup_cmd == "export":
        _sync_vault_from_runtime(pull=True)
        st = load_config_state()
        if st.get("sshKeyPath"):
            st["sshKeyPath"] = _normalize_portable_ssh_key_path(st.get("sshKeyPath"))
        rt = load_runtime_secrets()
        sec_payload = {k: str(rt.get(k) or "") for k in SECRET_CONFIG_KEYS}
        sub_map = rt.get("subUrlsById") if isinstance(rt.get("subUrlsById"), dict) else {}
        sec_payload["subUrlsById"] = {str(k): str(v) for k, v in sub_map.items() if str(v or "").strip()}
        tok_map = rt.get("remoteSubTokensByProfileId") if isinstance(rt.get("remoteSubTokensByProfileId"), dict) else {}
        sec_payload["remoteSubTokensByProfileId"] = {str(k): str(v) for k, v in tok_map.items() if str(v or "").strip()}
        payload = {
            "formatVersion": 3,
            "exportedAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "config": st,
            "secrets": sec_payload,
            "appSettings": _collect_backup_app_settings(),
        }
        if not pw:
            _atomic_write_json(p, payload, indent=2, sort_keys=True, mode=0o600)
            print(f"[OK] Backup exported -> {p}")
            return 0
        if app_bin is None:
            print(f"{err_tag()} {tr('Не найден бинарник shytokryto.app для шифрования AES-256-GCM', 'shytokryto.app binary not found for AES-256-GCM encryption')}", file=sys.stderr)
            return 1
        p.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="shytokryto_bkp_") as td:
            td_p = pathlib.Path(td)
            plain_p = td_p / "plain.json"
            enc_p = td_p / "enc.json"
            _atomic_write_json(plain_p, payload, indent=2, sort_keys=True, mode=0o600)
            c_env = sub_env()
            c_env["SHYTOKRYTO_BACKUP_PASS"] = pw
            rc = subprocess.run([str(app_bin), "--cli-encrypt-backup", str(plain_p), str(enc_p)], env=c_env, capture_output=True, timeout=15).returncode
            if rc != 0 or not enc_p.exists():
                print(f"{err_tag()} {tr('Ошибка шифрования бэкапа', 'Failed to encrypt backup')}", file=sys.stderr)
                return 1
            os.chmod(enc_p, 0o600)
            shutil.copy2(enc_p, p)
            os.chmod(p, 0o600)
        print(f"[OK] Encrypted backup exported -> {p}")
        return 0

    if args.backup_cmd == "import":
        if not p.exists():
            print(f"{err_tag()} File not found: {p}", file=sys.stderr)
            return 1
        try:
            raw_text = p.read_text(encoding="utf-8")
            raw = json.loads(raw_text)
        except Exception as exc:
            print(f"{err_tag()} {tr('Некорректный или повреждённый файл резервной копии:', 'Invalid or corrupted backup file:')} {exc}", file=sys.stderr)
            return 1
        if not isinstance(raw, dict):
            print(f"{err_tag()} {tr('Некорректный формат файла резервной копии', 'Invalid backup file format')}", file=sys.stderr)
            return 1
        if isinstance(raw, dict) and raw.get("encrypted") is True and raw.get("combinedB64"):
            if not pw and sys.stdin.isatty():
                pw = getpass.getpass(tr("Пароль резервной копии: ", "Backup password: ")).strip()
            if not pw:
                print(f"{err_tag()} {tr('Укажи пароль через --password для расшифровки бэкапа', 'Provide --password to decrypt backup')}", file=sys.stderr)
                return 1
            if app_bin is None:
                print(f"{err_tag()} {tr('Не найден бинарник shytokryto.app для расшифровки бэкапа', 'shytokryto.app binary not found for decryption')}", file=sys.stderr)
                return 1
            with tempfile.TemporaryDirectory(prefix="shytokryto_dec_") as td:
                dec_p = pathlib.Path(td) / "dec.json"
                c_env = sub_env()
                c_env["SHYTOKRYTO_BACKUP_PASS"] = pw
                rc = subprocess.run([str(app_bin), "--cli-decrypt-backup", str(p), str(dec_p)], env=c_env, capture_output=True, timeout=15).returncode
                if rc != 0 or not dec_p.exists():
                    print(f"{err_tag()} {tr('Неверный пароль или повреждённый файл бэкапа', 'Wrong password or corrupted backup')}", file=sys.stderr)
                    return 1
                try:
                    raw = json.loads(dec_p.read_text(encoding="utf-8"))
                except Exception as exc:
                    print(f"{err_tag()} {tr('Некорректный формат расшифрованного бэкапа:', 'Invalid decrypted backup format:')} {exc}", file=sys.stderr)
                    return 1
                if not isinstance(raw, dict):
                    print(f"{err_tag()} {tr('Некорректный формат файла резервной копии', 'Invalid backup file format')}", file=sys.stderr)
                    return 1

        cfg = raw.get("config") if isinstance(raw.get("config"), dict) else raw
        sec = raw.get("secrets") if isinstance(raw.get("secrets"), dict) else None
        app_set = raw.get("appSettings") if isinstance(raw.get("appSettings"), dict) else {}
        new_rt = {}
        if sec:
            for k in SECRET_CONFIG_KEYS:
                raw_val = sec.get(k)
                if raw_val is not None and str(raw_val).strip():
                    new_rt[k] = str(raw_val) if k == "panel3xuiPassword" else str(raw_val).strip()
            if isinstance(sec.get("subUrlsById"), dict):
                new_rt["subUrlsById"] = {str(k): str(v).strip() for k, v in sec["subUrlsById"].items() if str(v or "").strip()}
            if isinstance(sec.get("remoteSubTokensByProfileId"), dict):
                new_rt["remoteSubTokensByProfileId"] = {str(k): str(v).strip() for k, v in sec["remoteSubTokensByProfileId"].items() if str(v or "").strip()}
        _ensure_v2_state(cfg, new_rt)
        if "openWindowOnLaunch" in app_set:
            cfg["openWindowOnLaunch"] = (str(app_set["openWindowOnLaunch"]).lower() == "true")
        elif "openWindowOnLaunch" not in cfg:
            cfg["openWindowOnLaunch"] = False
        if "autoGenerateProfileName" in app_set:
            cfg["autoGenerateProfileName"] = (str(app_set["autoGenerateProfileName"]).lower() == "true")
        elif "autoGenerateProfileName" not in cfg:
            cfg["autoGenerateProfileName"] = True
        if "alwaysShowQrCodes" in app_set:
            cfg["alwaysShowQrCodes"] = (str(app_set["alwaysShowQrCodes"]).lower() == "true")
        elif "alwaysShowQrCodes" not in cfg:
            cfg["alwaysShowQrCodes"] = False
        if cfg.get("serverIp"):
            norm_k = _normalize_portable_ssh_key_path(cfg.get("sshKeyPath"))
            cfg["sshKeyPath"] = norm_k
            if not _IS_SANDBOXED:
                cfg["sshTarget"] = _ensure_ssh_config_alias(
                    cfg.get("sshTarget"),
                    cfg.get("serverIp"),
                    cfg.get("vpsCountryCode", "DE"),
                    norm_k,
                )
        save_runtime_secrets(new_rt)
        save_config_state(cfg)
        _sync_vault_from_runtime()
        if not _IS_SANDBOXED and shutil.which("defaults"):
            subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.hasCompletedOnboarding", "-bool", "true"], check=False)
            str_map = {
                "lang": "shytokryto.lang",
                "appearance": "shytokryto.appearance",
                "presenceMode": "shytokryto.presenceMode",
                "menubarTintMode": "shytokryto.menubarTintMode",
                "desktopNotificationLevel": "shytokryto.desktopNotificationLevel",
                "inAppToastLevel": "shytokryto.inAppToastLevel",
            }
            for s_k, ud_k in str_map.items():
                if app_set.get(s_k):
                    subprocess.run(["defaults", "write", APP_DOMAIN, ud_k, "-string", str(app_set[s_k])], check=False)
            bool_map = {
                "openWindowOnLaunch": "shytokryto.openWindowOnLaunch",
                "desktopNotifications": "shytokryto.desktopNotifications",
                "pingOnRoutesOpen": "shytokryto.pingOnRoutesOpen",
                "livePing": "shytokryto.autoPingEnabled.v2",
                "autoFallback": "shytokryto.autoFallbackEnabled",
                "vpnFallbackToVps": "shytokryto.vpnFallbackToVps",
                "proxyAzIpLock": "shytokryto.proxyAzIpLock",
                "autoRefreshSub": "shytokryto.autoRefreshSubEnabled",
            }
            for b_k, ud_k in bool_map.items():
                if b_k in app_set:
                    b_str = "true" if str(app_set[b_k]).lower() == "true" else "false"
                    subprocess.run(["defaults", "write", APP_DOMAIN, ud_k, "-bool", b_str], check=False)
            if "livePingInterval" in app_set:
                try:
                    subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.autoPingInterval", "-int", str(int(app_set["livePingInterval"]))], check=False)
                except ValueError:
                    pass
        apply_script = resolve_apply_script()
        if apply_script.exists():
            subprocess.run([sys.executable, str(apply_script), "--force-restart"], env=sub_env(), check=False)
        post_app_notification()
        print(f"[OK] Backup restored from {p}")
        return 0
    return 1


def cmd_reset(args):
    if not _confirm_destructive_cli(
        tr(
            "Сбросить настройки ЭТОГО Mac (удалить только локальные профили/ключи и профили этого Mac на VPS; сам VPS останется целым)?",
            "Reset THIS Mac (revoke only this Mac's profiles on VPS, stop tunnel & Kill Switch, clear SecretsVault; VPS stays intact)?",
        ),
        yes=getattr(args, "yes", False),
    ):
        print(f"{err_tag()} {tr('Отменено (передай --yes для подтверждения)', 'Cancelled (pass --yes to confirm)')}", file=sys.stderr)
        return 1

    st = load_config_state()
    if not _IS_SANDBOXED:
        _remove_this_mac_profiles_from_vps(st, timeout=8)
        if CORE_CTL_DIR.exists():
            with _desired_lock(exclusive=True):
                try:
                    cur = json.loads(CORE_DESIRED.read_text(encoding="utf-8")) if CORE_DESIRED.exists() else {}
                except Exception:
                    cur = {}
                cur["enabled"] = False
                cur["killswitchDisabled"] = True
                cur["flushDnsNonce"] = int(cur.get("flushDnsNonce") or 0) + 1
                cur["clearLogNonce"] = int(cur.get("clearLogNonce") or 0) + 1
                cur["generation"] = int(cur.get("generation") or 0) + 1
                _atomic_write_json(CORE_DESIRED, cur)
                if CORE_WAKEUP.exists():
                    try:
                        fd = os.open(str(CORE_WAKEUP), os.O_WRONLY | os.O_NONBLOCK)
                        try:
                            os.write(fd, b"wake\n")
                        finally:
                            os.close(fd)
                    except Exception:
                        pass
        if shutil.which("dscacheutil"):
            subprocess.run(["dscacheutil", "-flushcache"], capture_output=True)
        _remove_managed_ssh_aliases()
        for hc_log in (_REAL_HOME / "Library/Logs/shytokryto-healthcheck.log", pathlib.Path("/tmp/shytokryto-healthcheck.log")):
            try:
                hc_log.unlink(missing_ok=True)
            except Exception:
                pass

    for p in (
        SUPPORT_DIR / "secrets.vault",
        RUNTIME_SECRETS_JSON,
        SUPPORT_DIR / "vps_health.json",
        SUPPORT_DIR / "rules_status.json",
        SUPPORT_DIR / "provider_status.json",
        SUPPORT_DIR / "bg_check_status.json",
        SUPPORT_DIR / "ui_state.json",
        VAULT_KEY_PATH,
    ):
        try:
            p.unlink(missing_ok=True)
        except Exception:
            pass
    if (SUPPORT_DIR / "backups").is_dir():
        shutil.rmtree(SUPPORT_DIR / "backups", ignore_errors=True)
    if SUPPORT_DIR.is_dir():
        for pc in SUPPORT_DIR.glob("provider_cache*.json"):
            try:
                pc.unlink(missing_ok=True)
            except Exception:
                pass

    fresh_prof = _make_default_profile()
    fresh_prof.pop("remoteSubToken", None)
    fresh_state = {
        "schemaVersion": 2,
        "coreEngine": "mihomo",
        "vpsCountryCode": "DE",
        "visionPort": "443",
        "serverPort": "443",
        "xhttpPort": "8443",
        "panelPort": "33489",
        "transport": "tcp",
        "xhttpPath": "/api/v2/stream",
        "fingerprint": "chrome",
        "profiles": [fresh_prof],
        "activeProfileId": fresh_prof["id"],
        "selectedProfileId": fresh_prof["id"],
        "subscriptions": [],
        "autoGenerateProfileName": True,
        "alwaysShowQrCodes": False,
        "requireBiometricAuth": True,
    }
    save_config_state(fresh_state)
    apply_script = resolve_apply_script()
    if apply_script.exists():
        subprocess.run([sys.executable, str(apply_script)], env=sub_env(), capture_output=True)

    if not _IS_SANDBOXED and shutil.which("defaults"):
        subprocess.run(["defaults", "write", APP_DOMAIN, "shytokryto.hasCompletedOnboarding", "-bool", "false"], capture_output=True)
        for tel_k in (
            "shytokryto.vpsUptimeSeconds",
            "shytokryto.vpsUptimeFetchedAt",
            "shytokryto.vpsRebootRequired",
            "shytokryto.lastSyncedSubgenSha256",
            "shytokryto.chainFailedMap",
            "shytokryto.azCompatOrder",
            "shytokryto.subStatusById",
            "shytokryto.lastDepUpdateCheckAt",
            "shytokryto.lastAutoCheckUpdatesAt",
        ):
            subprocess.run(["defaults", "delete", APP_DOMAIN, tel_k], capture_output=True)
        post_app_notification()

    if getattr(args, "json", False):
        print(json.dumps({"ok": True, "sandboxed": _IS_SANDBOXED}, ensure_ascii=False, indent=2))
    else:
        print(f"[OK] {tr('Настройки этого Mac сброшены (VPS и другие Mac не затронуты)', 'This Mac configuration reset (VPS & other Macs untouched)')}")
    return 0


def cmd_uninstall(args):
    if not _confirm_destructive_cli(
        tr(
            "Полностью удалить shytokryto с Mac (службы, pf Kill Switch, LaunchAgent, политики браузеров, запреты обновлений ПО brew pin/HOMEBREW_FORBIDDEN_*, ключи и приложение; сам VPS останется целым)?",
            "Uninstall shytokryto from this Mac (removes daemons, pf Kill Switch, LaunchAgent, browser policies, software update locks brew pin/HOMEBREW_FORBIDDEN_*, vault, CLI & app; VPS remains intact)?",
        ),
        yes=getattr(args, "yes", False),
    ):
        print(f"{err_tag()} {tr('Отменено (передай --yes для подтверждения)', 'Cancelled (pass --yes to confirm)')}", file=sys.stderr)
        return 1

    if _IS_SANDBOXED:
        for d in (SUPPORT_DIR, CONFIG_DIR, CORE_CTL_DIR):
            shutil.rmtree(d, ignore_errors=True)
        try:
            CORE_STATUS.unlink(missing_ok=True)
        except Exception:
            pass
        if getattr(args, "json", False):
            print(json.dumps({"ok": True, "sandboxed": True}, ensure_ascii=False, indent=2))
        else:
            print(f"[OK] {tr('Тестовая песочница shytokryto очищена (система не затронута)', 'Sandboxed shytokryto state removed (host untouched)')}")
        return 0

    st = load_config_state()
    _remove_this_mac_profiles_from_vps(st, timeout=8)

    subprocess.run(["osascript", "-e", f'tell application id "{APP_DOMAIN}" to quit'], capture_output=True, timeout=5)
    for _ in range(25):
        if subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode != 0:
            break
        time.sleep(0.15)
    if subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode == 0:
        subprocess.run(["pkill", "-x", "shytokryto"], capture_output=True)
        for _ in range(15):
            if subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode != 0:
                break
            time.sleep(0.15)
    if subprocess.run(["pgrep", "-x", "shytokryto"], capture_output=True).returncode == 0:
        subprocess.run(["pkill", "-9", "-x", "shytokryto"], capture_output=True)
        time.sleep(0.2)

    root_script = (
        "launchctl bootout system/local.shytokryto.killswitch 2>/dev/null || true; "
        "for _ in $(seq 1 30); do launchctl print system/local.shytokryto.killswitch >/dev/null 2>&1 || break; sleep 0.2; done; "
        "pfctl -a com.apple/shytokryto -F all 2>/dev/null || true; "
        "if [ -s /var/run/shytokryto-pf.token ]; then "
        "pf_tok=\"$(tr -cd '0-9' < /var/run/shytokryto-pf.token 2>/dev/null || true)\"; "
        "[ -n \"$pf_tok\" ] && pfctl -X \"$pf_tok\" 2>/dev/null || true; fi; "
        "launchctl bootout system/local.shytokryto.core 2>/dev/null || true; "
        "launchctl bootout system/local.clash.watchdog 2>/dev/null || true; "
        "rm -rf /Library/LaunchDaemons/local.shytokryto.core.plist /Library/LaunchDaemons/local.shytokryto.killswitch.plist "
        "/usr/local/bin/shytokryto-cored.sh /usr/local/bin/shytokryto-killswitch.sh /etc/pf.shytokryto-killswitch.conf "
        "/var/db/shytokryto /var/db/shytokryto-killswitch.disabled /var/run/shytokryto-killswitch.frozen "
        "/var/run/shytokryto-killswitch.armed /var/run/shytokryto-killswitch.reset /var/run/shytokryto-killswitch.pipe "
        "/var/run/shytokryto-pf.token /var/run/shytokryto-cored-child.pid /var/run/shytokryto-captive-until "
        "/var/log/shytokryto-core.log "
        "/Library/LaunchDaemons/local.clash.watchdog.plist /usr/local/bin/clash-watchdog.sh "
        "/etc/pf.clash-freeze.conf /var/db/clash-watchdog.disabled /var/run/clash-watchdog.*; "
        "dscacheutil -flushcache 2>/dev/null || true; killall -HUP mDNSResponder 2>/dev/null || true"
    )
    has_daemons = any(
        os.path.exists(p)
        for p in (
            "/Library/LaunchDaemons/local.shytokryto.core.plist",
            "/Library/LaunchDaemons/local.shytokryto.killswitch.plist",
            "/var/db/shytokryto",
            "/var/run/shytokryto-pf.token",
        )
    )
    if has_daemons:
        if os.geteuid() == 0:
            subprocess.run(["/bin/bash", "-c", root_script], check=False)
        else:
            r_adm = subprocess.run(["sudo", "/bin/bash", "-c", root_script], check=False)
            if r_adm.returncode != 0 and (
                os.path.exists("/Library/LaunchDaemons/local.shytokryto.core.plist")
                or os.path.exists("/Library/LaunchDaemons/local.shytokryto.killswitch.plist")
            ):
                print(f"{err_tag()} {tr('Удаление отменено — нужны права sudo/администратора', 'Uninstall cancelled — sudo/administrator privileges required')}", file=sys.stderr)
                return 1
    else:
        subprocess.run(["dscacheutil", "-flushcache"], capture_output=True)
        subprocess.run(["killall", "-HUP", "mDNSResponder"], capture_output=True)

    uid = os.getuid()
    subprocess.run(["launchctl", "bootout", f"gui/{uid}/local.shytokryto.healthcheck"], capture_output=True)
    for p in (_REAL_HOME / "Library/LaunchAgents/local.shytokryto.healthcheck.plist", _REAL_HOME / "Library/Logs/shytokryto-healthcheck.log", pathlib.Path("/tmp/shytokryto-healthcheck.log")):
        try:
            p.unlink(missing_ok=True)
        except Exception:
            pass

    _revert_browser_policies_and_extensions()
    _remove_software_update_locks()
    _remove_managed_ssh_aliases()
    try:
        _disconnect_all_mcp_clients(home_dir=_REAL_HOME)
    except Exception:
        pass

    try:
        (_REAL_HOME / ".local/bin/shytokryto").unlink(missing_ok=True)
    except Exception:
        pass
    if shutil.which("osascript"):
        subprocess.run(
            ["osascript", "-e", 'tell application "System Events" to if (exists login item "shytokryto") then delete login item "shytokryto"'],
            capture_output=True,
        )

    shutil.rmtree(CONFIG_DIR, ignore_errors=True)
    shutil.rmtree(SUPPORT_DIR, ignore_errors=True)
    shutil.rmtree(pathlib.Path(f"/tmp/shytokryto-ssh-{uid}"), ignore_errors=True)
    if shutil.which("defaults"):
        subprocess.run(["defaults", "delete", APP_DOMAIN], capture_output=True)
    for app_p in (_REAL_HOME / "Applications/shytokryto.app", pathlib.Path("/Applications/shytokryto.app")):
        if app_p.exists():
            shutil.rmtree(app_p, ignore_errors=True)

    if getattr(args, "json", False):
        print(json.dumps({"ok": True, "sandboxed": False}, ensure_ascii=False, indent=2))
    else:
        print(f"[OK] {tr('shytokryto полностью удалён с Mac (VPS остался целым)', 'shytokryto completely uninstalled from Mac (VPS left intact)')}")
    return 0


def _attach_lang_option(parser, is_root=False):
    if not is_root and "--lang" not in parser._option_string_actions:
        parser.add_argument(
            "--lang",
            choices=["ru", "en"],
            default=argparse.SUPPRESS,
            help=tr("Язык вывода (ru|en)", "Output language (ru|en)"),
        )
    for act in parser._actions:
        if isinstance(act, argparse._SubParsersAction):
            seen = set()
            for sp in act.choices.values():
                if id(sp) not in seen:
                    seen.add(id(sp))
                    _attach_lang_option(sp, is_root=False)


def build_parser():
    p = argparse.ArgumentParser(
        prog="shytokryto",
        description=tr(
            f"Единый CLI для управления shytokryto v{CLI_VERSION} (sing-box + mihomo, маршруты, профили, VPS, Kill Switch, гостевой Wi‑Fi). Секреты никогда не выводятся.",
            f"Unified CLI for shytokryto v{CLI_VERSION} (sing-box + mihomo, routes, profiles, VPS, Kill Switch, Captive Wi‑Fi). Secrets are never printed.",
        ),
    )
    p.add_argument(
        "--lang",
        choices=["ru", "en"],
        default=None,
        help=tr(
            "Язык вывода (ru|en; работает в любой позиции; по умолчанию из настроек shytokryto.app)",
            "Output language (ru|en; accepted in any position; defaults to shytokryto.app setting)",
        ),
    )
    sub = p.add_subparsers(dest="cmd")

    ps = sub.add_parser("status", help=tr("Полный статус ядра, Kill Switch, LuLu, маршрутов и настроек", "Full status of engine, Kill Switch, LuLu, routes & settings"))
    ps.add_argument("--json", action="store_true")
    ps.add_argument("--no-ip", action="store_true")

    peng = sub.add_parser("engine", help=tr("Показать или переключить активное ядро (sing-box | mihomo)", "Show or switch active engine (sing-box | mihomo)"))
    peng.add_argument("target", nargs="?", choices=["sing-box", "mihomo"])
    peng.add_argument("--json", action="store_true")

    pcap = sub.add_parser("captive", help=tr("Вход в гостевой Wi‑Fi на 5 минут (on | off | status)", "5-minute Captive Wi‑Fi login pause (on | off | status)"))
    pcap.add_argument("action", nargs="?", choices=["on", "off", "status"], default="status")
    pcap.add_argument("--json", action="store_true")

    pr = sub.add_parser("route", help=tr("Просмотр, переключение и сохранение маршрутов", "List, switch and save routes"))
    rsub = pr.add_subparsers(dest="route_cmd")
    prl = rsub.add_parser("list", help=tr("Список категорий, пресетов и целей", "List categories, presets and targets"))
    prl.add_argument("--json", action="store_true")
    prs = rsub.add_parser("set", help=tr("Переключить маршрут: shytokryto route set <группа> <цель> (напр. world|ru|by|az|games|push|torrents|vpn-torrents-auto|vpn-torrents|manual; цели: vps|hy2|vpn-auto|vpn-wl|chain|chain-wl|direct|reject)", "Switch route: shytokryto route set <group> <target> (e.g. world|ru|by|az|games|push|torrents|vpn-torrents-auto|vpn-torrents|manual; targets: vps|hy2|vpn-auto|vpn-wl|chain|chain-wl|direct|reject)"))
    prs.add_argument("group")
    prs.add_argument("target")
    prs.add_argument("--json", action="store_true")
    prsv = rsub.add_parser("save", help=tr("Сохранить текущие маршруты как дефолт для sing-box и mihomo", "Save current routes as default"))
    prsv.add_argument("--json", action="store_true")

    pg = sub.add_parser("get", help=tr("Прочитать настройки shytokryto", "Read shytokryto settings"))
    pg.add_argument("key", nargs="?")
    pg.add_argument("--json", action="store_true")

    pset = sub.add_parser("set", help=tr("Изменить настройку и синхронизировать с shytokryto.app", "Update a setting & sync live with shytokryto.app"))
    pset.add_argument(
        "key",
        help=" | ".join(
            ["engine", "transport", "mode", "secondary-country", "directions", "forbid-direct-ru", "forbid-direct-by", "forbid-direct-az", "lan-bypass"]
            + list(BOOL_SETTINGS.keys())
            + ["auto-generate-profile-name", "always-show-qr", "menubar-tint-mode", "appearance", "presence", "rules-sync-hours", "desktop-notifications", "in-app-notifications", "live-ping-interval", "lang"]
        ),
    )
    pset.add_argument("value")
    pset.add_argument("--json", action="store_true")

    pp = sub.add_parser("ping", help=tr("Замерить пинг всех маршрутов и цепочек", "Measure latency of all routes & chains"))
    pp.add_argument("--json", action="store_true")

    pf = sub.add_parser("fix", help=tr("Проверить маршруты и автоматически починить при сбое", "Check routes and auto-repair if unhealthy"))
    pf.add_argument("--json", action="store_true")

    pdiag = sub.add_parser("diag", help=tr("Полная диагностика всех систем, сценариев, утечек и защиты", "Run full system, scenario, leak & protection diagnostics"))
    pdiag.add_argument("--json", action="store_true")
    pdiag.add_argument("--fix", nargs="?", const="all", default=None, metavar="ACTION_OR_ID", help=tr("Исправить все или конкретную проблему (--fix [id|action])", "Fix all or specific diagnostic item (--fix [id|action])"))

    pup = sub.add_parser("updates", help=tr("Проверить обновления app, sing-box, mihomo и LuLu", "Check app, sing-box, mihomo & LuLu updates"))
    pup.add_argument("--json", action="store_true")

    pupd = sub.add_parser("update", help=tr("Безутечно обновить компонент (app | sing-box | mihomo | lulu | rules_sync | deps | all)", "Zero-leak update component (app | sing-box | mihomo | lulu | rules_sync | deps | all)"))
    pupd.add_argument("target", choices=["app", "sing-box", "mihomo", "lulu", "rules_sync", "deps", "all"])

    sub.add_parser("on", help=tr("Включить VPN-туннель", "Turn VPN tunnel ON"))
    poff = sub.add_parser(
        "off",
        help=tr(
            "Выключить VPN-туннель (строгий Kill Switch продолжит блокировать сеть; для DIRECT используй --all)",
            "Turn VPN tunnel OFF (Strict Lockdown Kill Switch keeps network blocked; pass --all for DIRECT)",
        ),
    )
    poff.add_argument(
        "--all",
        action="store_true",
        help=tr("Также отключить Kill Switch и разрешить прямой выход (DIRECT)", "Also disable Kill Switch to restore DIRECT internet access"),
    )
    sub.add_parser("reconnect", help=tr("Переподключить активное ядро", "Reconnect active engine"))
    sub.add_parser("apply", help=tr("Пересобрать и применить профили sing-box и mihomo", "Rebuild & apply sing-box and mihomo profiles"))
    sub.add_parser("fix-core", help=tr("Пересобрать параметры ядра", "Rebuild core settings"))
    sub.add_parser("dns-flush", help=tr("Сбросить кэш DNS macOS (без пароля через системную службу)", "Flush macOS DNS cache (passwordless via system daemon)"))

    pks = sub.add_parser("ks", help=tr("Управление Kill Switch (on | off | status)", "Manage Kill Switch (on | off | status)"))
    pks.add_argument("action", choices=["on", "off", "status"])

    pvps = sub.add_parser("vps", help=tr("Управление сервером VPS по SSH (status | set | check | update | clean-logs | sync | sni-fallback | clean-other-macs | rotate-keys | clear)", "Manage VPS over SSH (status | set | check | update | clean-logs | sync | sni-fallback | clean-other-macs | rotate-keys | clear)"))
    vsub = pvps.add_subparsers(dest="vps_cmd")
    pvps_st = vsub.add_parser("status", help=tr("Статус подключённого VPS и метки времени проверок (без секретов)", "Configured VPS status & check timestamps (no secrets)"))
    pvps_st.add_argument("--json", action="store_true")
    for cmd_name in ("set", "add"):
        pvps_s = vsub.add_parser(cmd_name, help=tr("Подключить или обновить VPS по SSH: shytokryto vps set <ssh-адрес>", "Connect or sync VPS via SSH"))
        pvps_s.add_argument("ssh_target", help="root@203.0.113.10[:port] / ssh-alias")
        pvps_s.add_argument("--key", default="", help=tr("Путь к SSH-ключу (опц.)", "Optional SSH key path"))
        pvps_s.add_argument("--json", action="store_true")
    pvps_chk = vsub.add_parser("check", help=tr("Проверить ресурсы, службы и обновления VPS по SSH", "Check VPS resources, daemons & updates over SSH"))
    pvps_chk.add_argument("--json", action="store_true")
    pvps_upd = vsub.add_parser("update", help=tr("Перепроверить и безопасно обновить стек VPS (или --clean-only)", "Re-verify & safely update VPS stack (or --clean-only)"))
    pvps_upd.add_argument("--clean-only", action="store_true")
    pvps_upd.add_argument("--json", action="store_true")
    pvps_clogs = vsub.add_parser("clean-logs", help=tr("Полностью очистить логи и кэш apt на VPS без перезапуска туннеля", "Purge VPS logs & apt cache without restarting the tunnel"))
    pvps_clogs.add_argument("--json", action="store_true")
    pvps_sync = vsub.add_parser("sync", help=tr("Синхронизировать профили, subgen и UA-гарды с VPS по SSH", "Push profiles, subgen & Caddy UA guard to VPS over SSH"))
    pvps_sync.add_argument("--json", action="store_true")
    pvps_sync.add_argument("--profile-only", action="store_true", help=tr("Отправить только профили, subgen и Caddy UA-гарды без чтения server-export", "Push only profiles, subgen & Caddy UA guard without pulling server export"))
    pvps_cln = vsub.add_parser("clean-other-macs", help=tr("Удалить с VPS профили и ссылки других Mac (профили этого Mac сохранятся)", "Remove other Macs' profiles & /sub-*/ URLs from VPS"))
    pvps_cln.add_argument("--yes", action="store_true")
    pvps_cln.add_argument("--json", action="store_true")
    pvps_rot = vsub.add_parser("rotate-keys", help=tr("Перевыпустить VLESS UUID, Reality Short ID и Hysteria2 пароль на VPS", "Rotate VLESS UUID, Reality Short ID & Hysteria2 password on VPS"))
    pvps_rot.add_argument("--yes", action="store_true")
    pvps_rot.add_argument("--json", action="store_true")
    pvps_fb = vsub.add_parser("sni-fallback", help=tr("Управление резервным SNI 8444/tcp на VPS (status | on | off)", "Manage 8444/tcp Fallback SNI on VPS (status | on | off)"))
    pvps_fb.add_argument("action", choices=["status", "on", "off"], nargs="?", default="status")
    pvps_fb.add_argument("--domain", default="", help=tr("SNI-домен (по умолчанию dl.google.com)", "SNI domain (default dl.google.com)"))
    pvps_fb.add_argument("--port", type=int, default=0, help=tr("Порт резервного SNI (по умолчанию 8444)", "Fallback SNI port (default 8444)"))
    pvps_fb.add_argument("--json", action="store_true")
    vsub.add_parser("clear", help=tr("Очистить параметры VPS", "Clear VPS configuration"))

    pprof = sub.add_parser("profile", help=tr("Управление профилями маршрутизации (list | use | create | rename | subs | delete | import)", "Manage routing profiles (list | use | create | rename | subs | delete | import)"))
    psub = pprof.add_subparsers(dest="profile_cmd")
    ppl = psub.add_parser("list", help=tr("Список всех профилей маршрутизации", "List all routing profiles"))
    ppl.add_argument("--json", action="store_true")
    ppu = psub.add_parser("use", help=tr("Переключиться на профиль", "Switch active profile"))
    ppu.add_argument("target")
    ppu.add_argument("--json", action="store_true")
    ppc = psub.add_parser("create", help=tr("Создать новый профиль", "Create a new profile"))
    ppc.add_argument(
        "name",
        nargs="?",
        default="",
        help=tr("Имя профиля (необязательно — автоимя Вега/Сириус…)", "Optional profile name (auto-named Vega/Sirius… if omitted)"),
    )
    ppc.add_argument("--mode", choices=["dual", "vps_only", "vpn_only"], default="dual")
    ppc.add_argument("--from", dest="source", default="")
    ppc.add_argument("--use", action="store_true")
    ppc.add_argument("--json", action="store_true")
    ppren = psub.add_parser("rename", help=tr("Переименовать профиль", "Rename a profile"))
    ppren.add_argument("target")
    ppren.add_argument("new_name")
    ppren.add_argument("--json", action="store_true")
    ppsubs = psub.add_parser("subs", help=tr("Показать или задать подписки профиля", "Show or assign profile subscriptions"))
    ppsubs.add_argument("--profile", default="")
    ppsubs.add_argument("--json", action="store_true")
    ppsubs_sub = ppsubs.add_subparsers(dest="subs_action")
    ppsubs_l = ppsubs_sub.add_parser("list", help=tr("Список подписок профиля", "List subscriptions of a profile"))
    ppsubs_l.add_argument("--profile", default="")
    ppsubs_l.add_argument("--json", action="store_true")
    ppsubs_s = ppsubs_sub.add_parser("set", help=tr("Назначить подписки профилю", "Assign subscriptions to a profile"))
    ppsubs_s.add_argument(
        "targets",
        help=tr("Имена/ID подписок через запятую или 'all'", "Comma-separated subscription names/IDs or 'all'"),
    )
    ppsubs_s.add_argument("--profile", default="")
    ppsubs_s.add_argument("--json", action="store_true")
    ppd = psub.add_parser("delete", help=tr("Удалить профиль", "Delete a profile"))
    ppd.add_argument("target")
    ppd.add_argument("--json", action="store_true")
    ppi = psub.add_parser("import", help=tr("Импортировать профиль из стороннего клиента", "Import a profile from another client"))
    ppi.add_argument("from_name")
    ppi.add_argument("--json", action="store_true")

    psub_p = sub.add_parser("sub", help=tr("Управление подписками VPN (list | add | remove | enable | disable | refresh)", "Manage VPN subscriptions (list | add | remove | enable | disable | refresh)"))
    ssub = psub_p.add_subparsers(dest="sub_cmd")
    ps_l = ssub.add_parser("list", help=tr("Список подписок VPN", "List VPN subscriptions"))
    ps_l.add_argument("--json", action="store_true")
    ps_a = ssub.add_parser("add", help=tr("Добавить подписку (URL или конфиг)", "Add subscription (URL or config)"))
    ps_a.add_argument("url")
    ps_a.add_argument("--name", default="")
    ps_a.add_argument("--json", action="store_true")
    ps_r = ssub.add_parser("remove", help=tr("Удалить подписку", "Remove subscription"))
    ps_r.add_argument("target")
    ps_r.add_argument("--json", action="store_true")
    ps_en = ssub.add_parser("enable", help=tr("Включить подписку", "Enable subscription"))
    ps_en.add_argument("target")
    ps_en.add_argument("--json", action="store_true")
    ps_dis = ssub.add_parser("disable", help=tr("Отключить подписку", "Disable subscription"))
    ps_dis.add_argument("target")
    ps_dis.add_argument("--json", action="store_true")
    ps_ref = ssub.add_parser("refresh", help=tr("Обновить узлы всех активных подписок", "Refresh nodes for all active subscriptions"))
    ps_ref.add_argument("--json", action="store_true")

    prules = sub.add_parser("rules", help=tr("Синхронизация и статус чистых баз правил (sync | status)", "Clean rule-sets sync & status (sync | status)"))
    rls_sub = prules.add_subparsers(dest="rules_cmd")
    prls_sy = rls_sub.add_parser("sync", help=tr("Скачать и скомпилировать чистые базы правил", "Download & compile clean rule-sets"))
    prls_sy.add_argument("--force", action="store_true")
    prls_sy.add_argument("--offline", action="store_true")
    prls_sy.add_argument("--json", action="store_true")
    prls_st = rls_sub.add_parser("status", help=tr("Статус и дата обновления баз правил", "Rule-sets status & update timestamp"))
    prls_st.add_argument("--json", action="store_true")

    pmig = sub.add_parser("migrate", help=tr("Миграция конфигурации на Schema v2 и нормализация тегов (без вывода секретов)", "Migrate config to Schema v2 & normalize tags (no secrets printed)"))
    pmig.add_argument("--json", action="store_true")

    pbg = sub.add_parser("bg-check", help=tr("Тихая фоновая проверка правил, подписок, обновлений и VPS (LaunchAgent)", "Silent headless periodic check for LaunchAgent"))
    pbg.add_argument("--json", action="store_true")
    pbg.add_argument("--force", action="store_true")

    prule = sub.add_parser("rule", help=tr("Управление пользовательскими правилами (list | add | edit | enable | disable | remove)", "Manage custom routing rules (list | add | edit | enable | disable | remove)"))
    rul_sub = prule.add_subparsers(dest="rule_cmd")
    prl_l = rul_sub.add_parser("list", help=tr("Список пользовательских правил", "List custom routing rules"))
    prl_l.add_argument("--json", action="store_true")
    prl_a = rul_sub.add_parser("add", help=tr("Добавить пользовательское правило", "Add custom routing rule"))
    prl_a.add_argument("match_type")
    prl_a.add_argument("value")
    prl_a.add_argument("target")
    prl_a.add_argument("--note", default="")
    prl_e = rul_sub.add_parser("edit", help=tr("Изменить правило по индексу", "Edit custom rule by index"))
    prl_e.add_argument("index", type=int)
    prl_e.add_argument("--type", dest="match_type", default="")
    prl_e.add_argument("--value", default="")
    prl_e.add_argument("--target", default="")
    prl_e.add_argument("--note", default=None)
    prl_en = rul_sub.add_parser("enable", help=tr("Включить правило", "Enable custom rule"))
    prl_en.add_argument("index", type=int)
    prl_dis = rul_sub.add_parser("disable", help=tr("Отключить правило", "Disable custom rule"))
    prl_dis.add_argument("index", type=int)
    prl_rm = rul_sub.add_parser("remove", help=tr("Удалить правило", "Remove custom rule"))
    prl_rm.add_argument("index", type=int)

    pgame = sub.add_parser("game", help=tr("Управление списком игр (list | add | edit | enable | disable | remove)", "Manage games list (list | add | edit | enable | disable | remove)"))
    gm_sub = pgame.add_subparsers(dest="game_cmd")
    pgm_l = gm_sub.add_parser("list", help=tr("Список игр в категории «Игры»", "List configured games"))
    pgm_l.add_argument("--json", action="store_true")
    pgm_a = gm_sub.add_parser("add", help=tr("Добавить игру и её домены", "Add a game and its domains"))
    pgm_a.add_argument("name")
    pgm_a.add_argument("domains")
    pgm_e = gm_sub.add_parser("edit", help=tr("Изменить игру или список доменов", "Edit game name or domains"))
    pgm_e.add_argument("target")
    pgm_e.add_argument("--name", default="")
    pgm_e.add_argument("--domains", default="")
    pgm_en = gm_sub.add_parser("enable", help=tr("Включить правило игры", "Enable game rule"))
    pgm_en.add_argument("target")
    pgm_dis = gm_sub.add_parser("disable", help=tr("Отключить правило игры", "Disable game rule"))
    pgm_dis.add_argument("target")
    pgm_rm = gm_sub.add_parser("remove", help=tr("Удалить игру", "Remove game"))
    pgm_rm.add_argument("target")

    pbk = sub.add_parser("backup", help=tr("Экспорт и восстановление полной резервной копии (export | import)", "Export or import full backup"))
    bk_sub = pbk.add_subparsers(dest="backup_cmd")
    pbk_ex = bk_sub.add_parser("export", help=tr("Экспортировать резервную копию", "Export backup archive"))
    pbk_ex.add_argument("path")
    pbk_ex.add_argument("--password", default=None, help=tr("Пароль для шифрования AES-256-GCM (или env SHYTOKRYTO_BACKUP_PASS)", "AES-256-GCM backup password (or SHYTOKRYTO_BACKUP_PASS env)"))
    pbk_im = bk_sub.add_parser("import", help=tr("Восстановить конфигурацию из копии", "Restore configuration from backup"))
    pbk_im.add_argument("path")
    pbk_im.add_argument("--password", default=None, help=tr("Пароль для расшифровки (или env SHYTOKRYTO_BACKUP_PASS)", "Backup decryption password (or SHYTOKRYTO_BACKUP_PASS env)"))

    preset = sub.add_parser("reset", help=tr("Сбросить настройки ЭТОГО Mac и отозвать его профили на VPS (VPS не пострадает)", "Reset THIS Mac & revoke its VPS profiles (VPS stays intact)"))
    preset.add_argument("--yes", action="store_true", help=tr("Подтвердить без интерактивного запроса", "Skip interactive confirmation prompt"))
    preset.add_argument("--json", action="store_true")

    pbr = sub.add_parser("browser", help=tr("Политики приватности, WebRTC и расширения браузеров (list | policy | webrtc | ext)", "Browser privacy policies, WebRTC & extensions (list | policy | webrtc | ext)"))
    bsub = pbr.add_subparsers(dest="browser_cmd")
    pbr_l = bsub.add_parser("list", help=tr("Список браузеров, политик и расширений", "List detected browsers, policies & extensions"))
    pbr_l.add_argument("--json", action="store_true")
    pbr_p = bsub.add_parser("policy", help=tr("Включить или отключить политику приватности браузера", "Enable or disable browser privacy policy"))
    pbr_p.add_argument("target", help=tr("Bundle ID, имя, индекс браузера или 'all'", "Browser bundle ID, name, index, or 'all'"))
    pbr_p.add_argument("state", choices=["on", "off"])
    pbr_p.add_argument("--json", action="store_true")
    pbr_w = bsub.add_parser("webrtc", help=tr("Включить или отключить строгую блокировку WebRTC UDP", "Enable or disable strict WebRTC UDP blocking"))
    pbr_w.add_argument("state", choices=["on", "off"])
    pbr_w.add_argument("--json", action="store_true")
    pbr_e = bsub.add_parser("ext", help=tr("Установить или удалить расширение приватности", "Install or remove privacy extension"))
    pbr_e.add_argument("ext", choices=["tz", "ub", "rtc", "all"])
    pbr_e.add_argument("target", help=tr("Bundle ID, имя, индекс браузера или 'all'", "Browser bundle ID, name, index, or 'all'"))
    pbr_e.add_argument("action", choices=["install", "remove"])
    pbr_e.add_argument("--json", action="store_true")

    puninst = sub.add_parser("uninstall", help=tr("Полностью удалить shytokryto с Mac (службы, Kill Switch, запреты обновлений ПО, ключи, приложение; VPS цел)", "Completely uninstall shytokryto from Mac (daemons, Kill Switch, software locks, vault, app; VPS stays intact)"))
    puninst.add_argument("--yes", action="store_true", help=tr("Подтвердить без интерактивного запроса", "Skip interactive confirmation prompt"))
    puninst.add_argument("--json", action="store_true")
    pmcp = sub.add_parser("mcp", help=tr("Запустить локальный MCP-сервер (stdio) или управлять подключениями ИИ-клиентов (clients | connect | disconnect)", "Run local stdio MCP server or manage AI clients (clients | connect | disconnect)"))
    msub = pmcp.add_subparsers(dest="mcp_cmd")
    pmcp_c = msub.add_parser("clients", help=tr("Список ИИ-клиентов и статус MCP", "List AI clients & MCP connection status"))
    pmcp_c.add_argument("--json", action="store_true")
    pmcp_con = msub.add_parser("connect", help=tr("Подключить MCP-сервер shytokryto к ИИ-клиенту", "Connect shytokryto MCP server to an AI client"))
    pmcp_con.add_argument("client")
    pmcp_con.add_argument("--json", action="store_true")
    pmcp_dis = msub.add_parser("disconnect", help=tr("Отключить MCP-сервер у клиента (или 'all')", "Disconnect MCP server from client (or 'all')"))
    pmcp_dis.add_argument("client")
    pmcp_dis.add_argument("--json", action="store_true")

    pdocs = sub.add_parser("docs", help=tr("Просмотр и поиск по встроенной «Справке» (list | read | search)", "List, read, or search built-in guides (list | read | search)"))
    dsub = pdocs.add_subparsers(dest="docs_cmd")
    pdocs_l = dsub.add_parser("list", help=tr("Список разделов «Справки»", "List built-in guide sections"))
    pdocs_l.add_argument("--json", action="store_true")
    pdocs_r = dsub.add_parser("read", help=tr("Прочитать раздел «Справки»", "Read a built-in guide section"))
    pdocs_r.add_argument("page", help=tr("Номер раздела 00..12 или имя файла .md", "Section number 00..12 or .md filename"))
    pdocs_r.add_argument("--json", action="store_true")
    pdocs_s = dsub.add_parser("search", help=tr("Поиск по всем разделам «Справки»", "Search across all built-in guides"))
    pdocs_s.add_argument("query")
    pdocs_s.add_argument("--limit", type=int, default=20)
    pdocs_s.add_argument("--json", action="store_true")

    pui = sub.add_parser("ui", help=tr("Увидеть активную вкладку окна shytokryto.app или открыть нужную (state | open)", "Inspect active shytokryto.app tab or open a section (state | open)"))
    uisub = pui.add_subparsers(dest="ui_cmd")
    pui_st = uisub.add_parser("state", help=tr("Текущая вкладка и состояние окна shytokryto.app", "Current tab & state of shytokryto.app window"))
    pui_st.add_argument("--json", action="store_true")
    pui_op = uisub.add_parser("open", help=tr("Открыть окно на нужной вкладке", "Open shytokryto.app on a target section"))
    pui_op.add_argument("section", nargs="?", default="routes")
    pui_op.add_argument("--rules-tab", dest="rules_tab", default="")
    pui_op.add_argument("--doc", default="")
    pui_op.add_argument("--profile", default="")
    pui_op.add_argument("--keep-onboarding", action="store_true")
    pui_op.add_argument("--json", action="store_true")

    pdisc = sub.add_parser("discover", help=tr("Найти домены, порты и процессы сервисов/игр (connections | lookup | search)", "Discover service/app/game domains, ports & processes (connections | lookup | search)"))
    disub = pdisc.add_subparsers(dest="discover_cmd")
    pdisc_c = disub.add_parser("connections", help=tr("Активные соединения и домены процессов (Mihomo)", "Active connections & process domains (Mihomo)"))
    pdisc_c.add_argument("--filter", default="")
    pdisc_c.add_argument("--watch", type=int, default=0)
    pdisc_c.add_argument("--limit", type=int, default=50)
    pdisc_c.add_argument("--json", action="store_true")
    pdisc_l = disub.add_parser("lookup", help=tr("Найти домены и пресеты по имени сервиса или игры", "Look up domains & presets for a service or game"))
    pdisc_l.add_argument("query")
    pdisc_l.add_argument("--limit", type=int, default=50)
    pdisc_l.add_argument("--offline", action="store_true")
    pdisc_l.add_argument("--json", action="store_true")
    pdisc_s = disub.add_parser("search", help=tr("Поиск по базе доменов и сервисов", "Search domains & services database"))
    pdisc_s.add_argument("query")
    pdisc_s.add_argument("--limit", type=int, default=50)
    pdisc_s.add_argument("--offline", action="store_true")
    pdisc_s.add_argument("--json", action="store_true")
    _attach_lang_option(p, is_root=True)
    return p


def main():
    global CLI_LANG
    CLI_LANG = detect_cli_lang(sys.argv[1:])
    parser = build_parser()
    args = parser.parse_args()
    if getattr(args, "lang", None):
        CLI_LANG = args.lang
    if not args.cmd:
        parser.print_help()
        return 0
    if args.cmd == "status":
        return cmd_status(args)
    if args.cmd == "engine":
        return cmd_engine(args)
    if args.cmd == "captive":
        return cmd_captive(args)
    if args.cmd == "route":
        if args.route_cmd == "list":
            return cmd_route_list(args)
        if args.route_cmd == "set":
            return cmd_route_set(args)
        if args.route_cmd == "save":
            return cmd_route_save(args)
        parser.parse_args(["route", "--help"])
        return 0
    if args.cmd == "get":
        return cmd_get(args)
    if args.cmd == "set":
        return cmd_set(args)
    if args.cmd == "ping":
        return cmd_ping(args)
    if args.cmd == "fix":
        return cmd_fix(args)
    if args.cmd == "diag":
        return cmd_diag(args)
    if args.cmd == "updates":
        return cmd_updates(args)
    if args.cmd == "update":
        return cmd_update(args)
    if args.cmd == "ks":
        return cmd_simple("ks", args.action)
    if args.cmd == "vps":
        return cmd_vps(args)
    if args.cmd == "profile":
        if not args.profile_cmd:
            parser.parse_args(["profile", "--help"])
            return 0
        return cmd_profile(args)
    if args.cmd == "sub":
        if not args.sub_cmd:
            parser.parse_args(["sub", "--help"])
            return 0
        return cmd_sub(args)
    if args.cmd == "rules":
        if not args.rules_cmd:
            parser.parse_args(["rules", "--help"])
            return 0
        return cmd_rules(args)
    if args.cmd == "migrate":
        return cmd_migrate(args)
    if args.cmd == "bg-check":
        return cmd_bg_check(args)
    if args.cmd == "rule":
        return cmd_rule(args)
    if args.cmd == "game":
        return cmd_game(args)
    if args.cmd == "backup":
        if not getattr(args, "backup_cmd", None):
            parser.parse_args(["backup", "--help"])
            return 0
        return cmd_backup(args)
    if args.cmd == "browser":
        return cmd_browser(args)
    if args.cmd == "reset":
        return cmd_reset(args)
    if args.cmd == "uninstall":
        return cmd_uninstall(args)
    if args.cmd == "mcp":
        return cmd_mcp_manage(args)
    if args.cmd == "docs":
        return cmd_docs(args)
    if args.cmd == "ui":
        return cmd_ui(args)
    if args.cmd == "discover":
        return cmd_discover(args)
    if args.cmd == "off":
        return cmd_simple("off", subarg=getattr(args, "all", False))
    return cmd_simple(args.cmd)


if __name__ == "__main__":
    raise SystemExit(main())
