#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Headless runtime configuration builder & reloader for shytokryto v0.1.4.

Manages headless background configuration of `local.shytokryto.core` (`mihomo`
primary + `sing-box` optional backup) without triggering GUI prompts or popups.
Never prints secret values to stdout/stderr.
"""
import json
import os
import pathlib
import subprocess
import sys

_HERE = pathlib.Path(__file__).resolve().parent
for _mod_dir in (str(_HERE), str(_HERE.parent / "vps")):
    if os.path.isdir(_mod_dir) and _mod_dir not in sys.path:
        sys.path.insert(0, _mod_dir)

from _common import (  # noqa: E402
    CACHE_FILE,
    CTL_DIR,
    DESIRED_FILE,
    MIHOMO_OUT,
    NOTIFY_NAME,
    RULES_DIR,
    RUNTIME_SECRETS_FILE,
    SECRET_CONFIG_KEYS,
    SINGBOX_OUT,
    STATE_FILE,
    SUPPORT_DIR,
    _IS_SANDBOXED,
    atomic_copy_file as _atomic_copy_file,
    atomic_write_text as _atomic_write_text,
    config_state_lock as _config_state_lock,
    desired_lock as _desired_lock,
    detect_cli_lang,
    find_runtime_script,
    secrets_lock as _secrets_lock,
    wake_daemon,
)


def detect_lang():
    return detect_cli_lang(check_argv=False)


LANG = detect_lang()


def tr(ru, en):
    return en if LANG == "en" else ru


def find_subgen_script() -> pathlib.Path:
    return find_runtime_script("vps/shytokryto-subgen.py", "subgen.py", __file__)


def _strip_secrets_and_sync_runtime(raw_state: dict):
    """Strip inline secrets and profile remoteSubToken into secrets_runtime.json."""
    with _secrets_lock():
        return _strip_secrets_and_sync_runtime_locked(raw_state)


def _strip_secrets_and_sync_runtime_locked(raw_state: dict):
    rt = {}
    if RUNTIME_SECRETS_FILE.exists():
        try:
            loaded_rt = json.loads(RUNTIME_SECRETS_FILE.read_text(encoding="utf-8"))
            if isinstance(loaded_rt, dict):
                rt = loaded_rt
        except Exception:
            rt = {}

    state_stripped = False
    rt_dirty = False

    for k in SECRET_CONFIG_KEYS:
        if k in raw_state:
            val = str(raw_state.pop(k) or "").strip()
            if val and not str(rt.get(k) or "").strip():
                rt[k] = val
                rt_dirty = True
            state_stripped = True

    subs = raw_state.get("subscriptions")
    if isinstance(subs, list):
        sub_map = dict(rt.get("subUrlsById")) if isinstance(rt.get("subUrlsById"), dict) else {}
        for s in subs:
            if isinstance(s, dict) and "url" in s:
                u = str(s.pop("url") or "").strip()
                sid = str(s.get("id") or "").strip()
                if u and sid and str(sub_map.get(sid) or "").strip() != u:
                    sub_map[sid] = u
                    if not str(rt.get("vpnSubUrl") or "").strip():
                        rt["vpnSubUrl"] = u
                    rt_dirty = True
                state_stripped = True
        if sub_map and sub_map != (rt.get("subUrlsById") or {}):
            rt["subUrlsById"] = sub_map
            rt_dirty = True

    profiles = raw_state.get("profiles")
    if isinstance(profiles, list):
        tok_map = (
            dict(rt.get("remoteSubTokensByProfileId"))
            if isinstance(rt.get("remoteSubTokensByProfileId"), dict)
            else {}
        )
        for p in profiles:
            if isinstance(p, dict) and "remoteSubToken" in p:
                tok = str(p.pop("remoteSubToken") or "").strip()
                pid = str(p.get("id") or "").strip()
                if tok and pid and str(tok_map.get(pid) or "").strip() != tok:
                    tok_map[pid] = tok
                    rt_dirty = True
                state_stripped = True
        if tok_map and tok_map != (rt.get("remoteSubTokensByProfileId") or {}):
            rt["remoteSubTokensByProfileId"] = tok_map
            rt_dirty = True

    if rt_dirty:
        _atomic_write_text(RUNTIME_SECRETS_FILE, json.dumps(rt, indent=2, ensure_ascii=False, sort_keys=True) + "\n", mode=0o600)
    return state_stripped


def _same_bytes(src_p: pathlib.Path, dst_p: pathlib.Path) -> bool:
    if not src_p.exists() or not dst_p.exists():
        return src_p.exists() == dst_p.exists()
    try:
        return src_p.read_bytes() == dst_p.read_bytes()
    except Exception:
        return False


def _update_active_profile_lan_bypass(raw_state: dict, enabled: bool, profile_id: str = None):
    active_id = str(raw_state.get("activeProfileId") or "").strip()
    target_id = str(profile_id or "").strip() or active_id
    profiles = raw_state.get("profiles")
    if not isinstance(profiles, list) or not profiles or not target_id or target_id == active_id:
        raw_state["lanBypass"] = enabled
    if not isinstance(profiles, list):
        return
    target_prof = None
    if target_id:
        for p in profiles:
            if isinstance(p, dict) and str(p.get("id") or "").strip() == target_id:
                target_prof = p
                break
    if target_prof is None and not str(profile_id or "").strip():
        for p in profiles:
            if isinstance(p, dict):
                target_prof = p
                break
    if target_prof is not None:
        target_prof["lanBypass"] = enabled


def main():
    args = sys.argv[1:]
    SUPPORT_DIR.mkdir(parents=True, exist_ok=True)
    if not STATE_FILE.exists():
        print(
            tr(
                f"[ОШИБКА] Конфигурация не найдена: {STATE_FILE}",
                f"[ERROR] Configuration not found: {STATE_FILE}",
            ),
            file=sys.stderr,
        )
        return 1

    with _config_state_lock(exclusive=True):
        raw_state = json.loads(STATE_FILE.read_text(encoding="utf-8"))
        dirty = _strip_secrets_and_sync_runtime(raw_state)
        profile_id = None

        for i, a in enumerate(args):
            if a == "--engine" and i + 1 < len(args) and args[i + 1] in ("sing-box", "mihomo"):
                raw_state["coreEngine"] = args[i + 1]
                dirty = True
            elif a == "--profile" and i + 1 < len(args):
                profile_id = args[i + 1]

        if "--lan-bypass-on" in args:
            _update_active_profile_lan_bypass(raw_state, True, profile_id=profile_id)
            dirty = True
        elif "--lan-bypass-off" in args:
            _update_active_profile_lan_bypass(raw_state, False, profile_id=profile_id)
            dirty = True

        refresh_sub = "--refresh-sub" in args

        if dirty:
            _atomic_write_text(STATE_FILE, json.dumps(raw_state, indent=2, ensure_ascii=False, sort_keys=True) + "\n", mode=0o600)
            if not _IS_SANDBOXED:
                subprocess.run(["/usr/bin/notifyutil", "-p", NOTIFY_NAME], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)

    profiles_list = raw_state.get("profiles") if isinstance(raw_state.get("profiles"), list) else []
    resolved_active_id = str(raw_state.get("activeProfileId") or "").strip()
    if not resolved_active_id and profiles_list:
        for p in profiles_list:
            if isinstance(p, dict) and p.get("id"):
                resolved_active_id = str(p["id"]).strip()
                break
    is_inactive_profile = bool(
        profile_id
        and resolved_active_id
        and profile_id.strip().lower() != resolved_active_id.lower()
    )

    ctl_writable = CTL_DIR.exists() and os.access(str(CTL_DIR), os.W_OK)
    mh_rules_prefix = "./rules"
    srs_rules_changed = False
    mh_rules_changed = False
    if ctl_writable and not is_inactive_profile and RULES_DIR.exists():
        rule_files = [
            p for p in RULES_DIR.iterdir()
            if p.is_file() and p.suffix in (".srs", ".mrs", ".yaml")
        ]
        if rule_files:
            ctl_rules_dir = CTL_DIR / "rules"
            ctl_rules_dir.mkdir(parents=True, exist_ok=True)
            ctl_rules_dir.chmod(0o700)
            for mf in rule_files:
                dst_mf = ctl_rules_dir / mf.name
                if not _same_bytes(mf, dst_mf):
                    _atomic_copy_file(mf, dst_mf, mode=0o600)
                    if mf.suffix == ".srs":
                        srs_rules_changed = True
                    else:
                        mh_rules_changed = True
            if not _IS_SANDBOXED and any(mf.suffix in (".mrs", ".yaml") for mf in rule_files):
                mh_rules_prefix = "./ctl/rules"

    subgen = find_subgen_script()
    if not subgen.exists():
        print(
            tr(
                f"[ОШИБКА] Генератор профилей не найден: {subgen}",
                f"[ERROR] Profile generator not found: {subgen}",
            ),
            file=sys.stderr,
        )
        return 1

    safe_prof_slug = "".join(c for c in str(profile_id or "") if c.isalnum() or c in "-_")
    sb_out = (SUPPORT_DIR / f"sing-box-{safe_prof_slug}.json") if (is_inactive_profile and safe_prof_slug) else SINGBOX_OUT
    mh_out = (SUPPORT_DIR / f"mihomo-{safe_prof_slug}.yaml") if (is_inactive_profile and safe_prof_slug) else MIHOMO_OUT

    cmd = [
        sys.executable,
        str(subgen),
        "--config",
        str(STATE_FILE),
        "--out",
        str(sb_out),
        "--out-mihomo",
        str(mh_out),
        "--mihomo-rules-prefix",
        mh_rules_prefix,
        "--cache",
        str(CACHE_FILE),
    ]
    if refresh_sub:
        cmd.append("--refresh-all-subs")
    elif CACHE_FILE.exists() or _IS_SANDBOXED:
        cmd.append("--offline-cache")
    if profile_id:
        cmd.extend(["--profile", profile_id])
    res_sub = subprocess.run(cmd, check=False)
    if res_sub.returncode != 0:
        print(
            tr(
                f"[ОШИБКА] Сборка профилей завершилась с кодом {res_sub.returncode}.",
                f"[ERROR] Profile generation failed with exit code {res_sub.returncode}.",
            ),
            file=sys.stderr,
        )
        return res_sub.returncode

    def _resolve_raw_core_engine() -> str:
        profs = raw_state.get("profiles")
        chosen_prof = None
        if isinstance(profs, list) and profs:
            want_pid = str(profile_id or raw_state.get("activeProfileId") or "").strip().lower()
            if want_pid:
                chosen_prof = next(
                    (pr for pr in profs if isinstance(pr, dict) and str(pr.get("id") or "").strip().lower() == want_pid),
                    None,
                )
            if chosen_prof is None and not profile_id:
                chosen_prof = next((pr for pr in profs if isinstance(pr, dict)), None)
        cand = str(raw_state.get("coreEngine") or (chosen_prof or {}).get("coreEngine") or "mihomo").strip()
        return "sing-box" if cand == "sing-box" else "mihomo"

    engine = _resolve_raw_core_engine()
    rules_changed = srs_rules_changed if engine == "sing-box" else mh_rules_changed

    if ctl_writable and not is_inactive_profile:
        dst_sb = CTL_DIR / "sing-box.json"
        dst_mh = CTL_DIR / "mihomo.yaml"
        active_unchanged = (
            _same_bytes(SINGBOX_OUT, dst_sb)
            if engine == "sing-box"
            else _same_bytes(MIHOMO_OUT, dst_mh)
        )

        if SINGBOX_OUT.exists() and not _same_bytes(SINGBOX_OUT, dst_sb):
            _atomic_copy_file(SINGBOX_OUT, dst_sb, mode=0o600)
        if MIHOMO_OUT.exists() and not _same_bytes(MIHOMO_OUT, dst_mh):
            _atomic_copy_file(MIHOMO_OUT, dst_mh, mode=0o600)

        with _desired_lock(exclusive=True):
            desired = {}
            if DESIRED_FILE.exists():
                try:
                    desired = json.loads(DESIRED_FILE.read_text(encoding="utf-8"))
                except Exception:
                    desired = {}
            force_restart = ("--force-restart" in args) or ("--relaunch" in args)
            prev_engine = str(desired.get("engine") or "mihomo")
            was_enabled = bool(desired.get("enabled"))
            needs_restart = (
                force_restart
                or (not active_unchanged)
                or rules_changed
                or (prev_engine != engine)
            )
            if needs_restart:
                desired["engine"] = engine
                desired["enabled"] = bool(was_enabled)
                desired["generation"] = int(desired.get("generation") or 0) + 1
                _atomic_write_text(DESIRED_FILE, json.dumps(desired, indent=2, ensure_ascii=False) + "\n", mode=0o600)
                wake_daemon()
                print(
                    tr(
                        f"[ГОТОВО] Профили обновлены и отправлены службе ядра ({engine}).",
                        f"[DONE] Profiles updated and signaled to core daemon ({engine}).",
                    )
                )
            else:
                print(
                    tr(
                        f"[ГОТОВО] Конфигурация ({engine}) не изменилась — активный туннель не прерывался.",
                        f"[OK] Config unchanged ({engine}) — active tunnel untouched.",
                    )
                )
    else:
        print(
            tr(
                f"[ГОТОВО] Профили {sb_out.name} и {mh_out.name} собраны.",
                f"[DONE] Profiles {sb_out.name} and {mh_out.name} generated.",
            )
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
