#!/bin/bash
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# Headless root supervisor LaunchDaemon for shytokryto (sing-box 1.14+ & mihomo 1.19+).
# Eliminates Clash Mi GUI popups and runtime sudo prompts completely.
# - 0 idle forks (bash builtins + FIFO wakeup)
# - Validates configs before copying into root-only `/var/db/shytokryto/runtime/`
# - Coordinates Captive Portal flags with Kill Switch

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
umask 077

BASE_DIR="/var/db/shytokryto"
RUNTIME_DIR="${BASE_DIR}/runtime"
CTL_DIR="${BASE_DIR}/ctl"
DESIRED_FILE="${CTL_DIR}/desired.json"
DESIRED_LOCK="${CTL_DIR}/desired.lock"
WAKE_PIPE="${CTL_DIR}/wakeup.pipe"
STATUS_FILE="${BASE_DIR}/status.json"
PID_FILE="/var/run/shytokryto-cored-child.pid"
KS_PIPE="/var/run/shytokryto-killswitch.pipe"
CORE_LOG="/var/log/shytokryto-core.log"

CORE_PID=""
ACTIVE_ENGINE=""
ACTIVE_GEN=""
LAST_DESIRED=""
LAST_RST=""
LAST_FLUSH_DNS=""
LAST_CLEAR_LOG=""
CAPTIVE_UNTIL=0
CRASH_STREAK=0
NEXT_START_AFTER=0
CORE_START_TS=0

mkdir -p "$BASE_DIR" "$RUNTIME_DIR" "$CTL_DIR"
chmod 755 "$BASE_DIR"
chmod 700 "$RUNTIME_DIR"

reset_core_log() {
  if [ -L "$CORE_LOG" ]; then
    rm -f "$CORE_LOG"
  fi
  install -m 600 -o root -g wheel /dev/null "$CORE_LOG"
}

if [ -f "$CORE_LOG" ] && [ ! -L "$CORE_LOG" ]; then
  chmod 600 "$CORE_LOG" 2>/dev/null || true
else
  reset_core_log
fi
if [ -f "${BASE_DIR}/cache.db" ] && [ ! -L "${BASE_DIR}/cache.db" ]; then
  chmod 600 "${BASE_DIR}/cache.db" 2>/dev/null || true
fi

kick_killswitch() {
  if [ -p "$KS_PIPE" ]; then
    # Non-blocking best-effort wake using O_NONBLOCK (never leaks hung subshells holding fd 4)
    python3 -c 'import os,sys
try:
    fd=os.open(sys.argv[1], os.O_WRONLY|os.O_NONBLOCK)
    try:
        os.write(fd, b"wake\n")
    finally:
        os.close(fd)
except OSError:
    pass' "$KS_PIPE" 2>/dev/null || true
  fi
}

utun_is_up() {
  ifconfig 2>/dev/null | awk '
    /^[^[:space:]:]+:/ {
      iface = $1
      sub(/:$/, "", iface)
      up_running = ($0 ~ /UP/ && $0 ~ /RUNNING/)
    }
    iface ~ /^utun[0-9]+$/ && up_running && /inet (172\.19\.0\.|198\.18\.0\.)/ { found = 1; exit }
    END { exit(found ? 0 : 1) }
  '
}

write_status() {
  local running="$1"
  local eng="$2"
  local pid_val="$3"
  local gen_val="$4"
  local err_msg="$5"
  local tmp_st="${STATUS_FILE}.tmp"
  python3 - "$tmp_st" "$STATUS_FILE" "$running" "$eng" "$pid_val" "$gen_val" "$err_msg" <<'PYEOF' 2>/dev/null || true
import json, os, pathlib, sys, time
tmp_p, dst_p, run_s, eng, pid_s, gen_s, err_s = sys.argv[1:8]
doc = {
    "running": run_s == "1",
    "engine": eng or "mihomo",
    "pid": int(pid_s or "0"),
    "generation": int(gen_s or "0"),
    "lastError": err_s or "",
    "updatedAt": int(time.time()),
}
p = pathlib.Path(tmp_p)
p.write_text(json.dumps(doc, ensure_ascii=False) + "\n", encoding="utf-8")
p.chmod(0o644)
os.replace(tmp_p, dst_p)
PYEOF
}

stop_core_child() {
  if [ -n "$CORE_PID" ] && kill -0 "$CORE_PID" 2>/dev/null; then
    kill -TERM "$CORE_PID" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$CORE_PID" 2>/dev/null || break
      sleep 0.15
    done
    if kill -0 "$CORE_PID" 2>/dev/null; then
      kill -KILL "$CORE_PID" 2>/dev/null || true
    fi
  fi
  CORE_PID=""
  rm -f "$PID_FILE"
}

reclaim_orphan_child() {
  [ -s "$PID_FILE" ] || return 0
  local old_pid="" old_comm=""
  IFS= read -r old_pid < "$PID_FILE" 2>/dev/null || true
  old_pid="${old_pid//[^0-9]/}"
  if [ -n "$old_pid" ] && [ "$old_pid" != "$$" ] && kill -0 "$old_pid" 2>/dev/null; then
    old_comm="$(ps -p "$old_pid" -o comm= 2>/dev/null || true)"
    case "$old_comm" in
      *sing-box*|*mihomo*)
        kill -TERM "$old_pid" 2>/dev/null || true
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          kill -0 "$old_pid" 2>/dev/null || break
          sleep 0.15
        done
        if kill -0 "$old_pid" 2>/dev/null; then
          kill -KILL "$old_pid" 2>/dev/null || true
        fi
        ;;
    esac
  fi
  rm -f "$PID_FILE"
}

cleanup() {
  stop_core_child
  kick_killswitch
  write_status "0" "${ACTIVE_ENGINE:-mihomo}" "0" "${ACTIVE_GEN:-0}" ""
}
trap cleanup EXIT
trap 'exit 0' INT TERM

ensure_pipe() {
  if [ ! -p "$WAKE_PIPE" ]; then
    rm -f "$WAKE_PIPE"
    mkfifo "$WAKE_PIPE"
  fi
  local owner_uid
  owner_uid="$(stat -f '%u:%g' "$CTL_DIR" 2>/dev/null || echo '0:0')"
  chown "$owner_uid" "$WAKE_PIPE" 2>/dev/null || true
  chmod 600 "$WAKE_PIPE" 2>/dev/null || true
  exec 4<>"$WAKE_PIPE"
}

find_bin() {
  local name="$1"
  if [ -x "/opt/homebrew/bin/${name}" ]; then
    printf '/opt/homebrew/bin/%s' "$name"
  elif [ -x "/usr/local/bin/${name}" ]; then
    printf '/usr/local/bin/%s' "$name"
  else
    return 1
  fi
}

reconcile() {
  local parsed
  parsed="$(python3 - "$DESIRED_FILE" "$DESIRED_LOCK" <<'PYEOF' 2>/dev/null || echo "0|mihomo|0|0|0|0|0|0|0"
import fcntl, json, os, stat, sys
desired_path, lock_path = sys.argv[1], sys.argv[2]
fd = -1
nofollow = getattr(os, "O_NOFOLLOW", 0)
try:
    fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | nofollow, 0o600)
    pst = os.lstat(os.path.dirname(lock_path))
    fst = os.fstat(fd)
    if not stat.S_ISREG(fst.st_mode):
        os.close(fd)
        fd = -1
    else:
        if pst.st_uid != 0 and (fst.st_uid != pst.st_uid or fst.st_gid != pst.st_gid):
            os.fchown(fd, pst.st_uid, pst.st_gid)
        os.fchmod(fd, 0o600)
        fcntl.flock(fd, fcntl.LOCK_SH)
except OSError:
    if fd >= 0:
        try:
            os.close(fd)
        except OSError:
            pass
    fd = -1
try:
    try:
        dfd = os.open(desired_path, os.O_RDONLY | nofollow)
    except OSError:
        print("0|mihomo|0|0|0|0|0|0|0")
        raise SystemExit(0)
    with os.fdopen(dfd, encoding="utf-8") as fh:
        if not stat.S_ISREG(os.fstat(fh.fileno()).st_mode):
            print("0|mihomo|0|0|0|0|0|0|0")
            raise SystemExit(0)
        d = json.load(fh)
    en = "1" if d.get("enabled") else "0"
    eng = "sing-box" if d.get("engine") == "sing-box" else "mihomo"
    gen = str(int(d.get("generation") or 0))
    ks_dis = "1" if d.get("killswitchDisabled") else "0"
    cap = str(int(d.get("captiveUntil") or 0))
    rst = str(int(d.get("resetKillswitch") or 0))
    res_cap = "1" if d.get("resumeAfterCaptive") else "0"
    fdns = str(int(d.get("flushDnsNonce") or 0))
    clog = str(int(d.get("clearLogNonce") or 0))
    print(f"{en}|{eng}|{gen}|{ks_dis}|{cap}|{rst}|{res_cap}|{fdns}|{clog}")
finally:
    if fd >= 0:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        os.close(fd)
PYEOF
)"
  local want_en want_eng want_gen want_ks_dis want_cap want_rst want_res_cap want_fdns want_clog
  IFS='|' read -r want_en want_eng want_gen want_ks_dis want_cap want_rst want_res_cap want_fdns want_clog <<< "$parsed"

  local ks_changed=0
  if [ "$want_ks_dis" = "1" ]; then
    if [ ! -f /var/db/shytokryto-killswitch.disabled ]; then
      touch /var/db/shytokryto-killswitch.disabled
      ks_changed=1
    fi
  else
    if [ -f /var/db/shytokryto-killswitch.disabled ]; then
      rm -f /var/db/shytokryto-killswitch.disabled
      ks_changed=1
    fi
  fi

  local now_ts
  now_ts="$(date +%s)"
  CAPTIVE_UNTIL=0
  if [ "${want_cap:-0}" -gt "$now_ts" ] 2>/dev/null; then
    CAPTIVE_UNTIL="$want_cap"
    printf '%s\n' "$want_cap" > /var/run/shytokryto-captive-until
    ks_changed=1
  else
    if [ -f /var/run/shytokryto-captive-until ]; then
      rm -f /var/run/shytokryto-captive-until
      ks_changed=1
    fi
    if [ "${want_cap:-0}" -gt 0 ] 2>/dev/null; then
      local cap_snap
      cap_snap="$(python3 - "$DESIRED_FILE" "$want_res_cap" "$DESIRED_LOCK" <<'PYEOF' 2>/dev/null || true
import fcntl, json, os, pathlib, stat, sys, tempfile
p = pathlib.Path(sys.argv[1])
resume = sys.argv[2] == "1"
nofollow = getattr(os, "O_NOFOLLOW", 0)
lfd = -1
try:
    lfd = os.open(sys.argv[3], os.O_CREAT | os.O_RDWR | nofollow, 0o600)
    pst = os.lstat(os.path.dirname(sys.argv[3]))
    fst = os.fstat(lfd)
    if not stat.S_ISREG(fst.st_mode):
        os.close(lfd)
        lfd = -1
    else:
        if pst.st_uid != 0 and (fst.st_uid != pst.st_uid or fst.st_gid != pst.st_gid):
            os.fchown(lfd, pst.st_uid, pst.st_gid)
        os.fchmod(lfd, 0o600)
        fcntl.flock(lfd, fcntl.LOCK_EX)
except OSError:
    if lfd >= 0:
        try:
            os.close(lfd)
        except OSError:
            pass
    lfd = -1
try:
    try:
        dfd = os.open(str(p), os.O_RDONLY | nofollow)
    except OSError:
        dfd = -1
    if dfd >= 0:
        with os.fdopen(dfd, encoding="utf-8") as fh:
            st = os.fstat(fh.fileno())
            if not stat.S_ISREG(st.st_mode):
                raise SystemExit(0)
            d = json.load(fh)
        d["captiveUntil"] = 0
        d["resumeAfterCaptive"] = False
        if resume:
            d["enabled"] = True
            d["generation"] = int(d.get("generation") or 0) + 1
        new_txt = json.dumps(d, ensure_ascii=False, indent=2, sort_keys=True) + "\n"
        tmp_path = None
        try:
            with tempfile.NamedTemporaryFile(
                mode="w",
                dir=str(p.parent),
                prefix=f".{p.stem}.{os.getpid()}.",
                suffix=".tmp",
                delete=False,
                encoding="utf-8",
            ) as tf:
                tmp_path = tf.name
                tf.write(new_txt)
            os.chown(tmp_path, st.st_uid, st.st_gid)
            os.chmod(tmp_path, 0o600)
            os.replace(tmp_path, p)
            tmp_path = None
        finally:
            if tmp_path and os.path.exists(tmp_path):
                try:
                    os.unlink(tmp_path)
                except OSError:
                    pass
        sys.stdout.write(new_txt + "x")
finally:
    if lfd >= 0:
        try:
            fcntl.flock(lfd, fcntl.LOCK_UN)
        except OSError:
            pass
        os.close(lfd)
PYEOF
)"
      if [ -n "$cap_snap" ]; then
        LAST_DESIRED="${cap_snap%x}"
      fi
      if [ "$want_res_cap" = "1" ]; then
        want_en="1"
        want_gen="$((want_gen + 1))"
      fi
      ks_changed=1
    fi
  fi

  if [ "${want_rst:-0}" -gt 0 ] 2>/dev/null && [ "${want_rst}" != "${LAST_RST:-0}" ]; then
    LAST_RST="$want_rst"
    touch /var/run/shytokryto-killswitch.reset
    ks_changed=1
  fi

  if [ "${want_fdns:-0}" -gt 0 ] 2>/dev/null && [ "${want_fdns}" != "${LAST_FLUSH_DNS:-0}" ]; then
    LAST_FLUSH_DNS="$want_fdns"
    /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
    /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
  fi

  if [ "${want_clog:-0}" -gt 0 ] 2>/dev/null && [ "${want_clog}" != "${LAST_CLEAR_LOG:-0}" ]; then
    LAST_CLEAR_LOG="$want_clog"
    if [ -L "$CORE_LOG" ]; then
      reset_core_log
    else
      : > "$CORE_LOG" 2>/dev/null || reset_core_log
      chmod 600 "$CORE_LOG" 2>/dev/null || true
    fi
  fi

  if [ "$want_en" != "1" ]; then
    local had_child=0
    [ -n "$CORE_PID" ] && had_child=1
    stop_core_child
    CRASH_STREAK=0
    NEXT_START_AFTER=0
    CORE_START_TS=0
    if [ "$had_child" = "1" ]; then
      /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
      /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
    fi
    kick_killswitch
    ACTIVE_ENGINE="$want_eng"
    ACTIVE_GEN="$want_gen"
    write_status "0" "$want_eng" "0" "$want_gen" ""
    return 0
  fi

  if [ "$ks_changed" = "1" ]; then
    kick_killswitch
  fi

  # If desired engine + generation already running & healthy, keep running untouched
  if [ -n "$CORE_PID" ] && kill -0 "$CORE_PID" 2>/dev/null && [ "$ACTIVE_ENGINE" = "$want_eng" ] && [ "$ACTIVE_GEN" = "$want_gen" ]; then
    return 0
  fi

  local now_chk
  now_chk="$(date +%s)"
  if [ -z "$CORE_PID" ] && [ "${NEXT_START_AFTER:-0}" -gt "$now_chk" ] 2>/dev/null; then
    return 1
  fi

  # Stop any legacy Clash Mi GUI/helper holding 127.0.0.1:9090 or utun
  killall "Clash Mi" "ClashMiService" "clashmi" 2>/dev/null || true

  if [ "$want_eng" = "mihomo" ]; then
    local mihomo_bin src_yaml dst_yaml cand_yaml
    if ! mihomo_bin="$(find_bin mihomo)"; then
      if [ -z "$CORE_PID" ] || ! kill -0 "$CORE_PID" 2>/dev/null; then
        NEXT_START_AFTER=$((now_chk + 30))
      fi
      write_status "0" "mihomo" "0" "$want_gen" "mihomo binary not found in /opt/homebrew/bin or /usr/local/bin"
      return 1
    fi
    src_yaml="${CTL_DIR}/mihomo.yaml"
    dst_yaml="${RUNTIME_DIR}/mihomo.yaml"
    cand_yaml="${RUNTIME_DIR}/mihomo.yaml.cand"
    if [ ! -f "$src_yaml" ] || [ -L "$src_yaml" ] || [ ! -s "$src_yaml" ]; then
      if [ -n "$CORE_PID" ] && kill -0 "$CORE_PID" 2>/dev/null; then
        write_status "1" "${ACTIVE_ENGINE:-$want_eng}" "$CORE_PID" "${ACTIVE_GEN:-$want_gen}" "mihomo.yaml not found"
      else
        NEXT_START_AFTER=$((now_chk + 30))
        write_status "0" "mihomo" "0" "$want_gen" "mihomo.yaml not found"
      fi
      return 1
    fi
    install -m 600 -o root -g wheel "$src_yaml" "$cand_yaml"
    if ! "$mihomo_bin" -d "$BASE_DIR" -f "$cand_yaml" -t >/dev/null 2>&1; then
      rm -f "$cand_yaml"
      if [ -n "$CORE_PID" ] && kill -0 "$CORE_PID" 2>/dev/null; then
        write_status "1" "${ACTIVE_ENGINE:-$want_eng}" "$CORE_PID" "${ACTIVE_GEN:-$want_gen}" "mihomo config validation failed"
      else
        NEXT_START_AFTER=$((now_chk + 30))
        write_status "0" "mihomo" "0" "$want_gen" "mihomo config validation failed"
      fi
      return 1
    fi
    mv -f "$cand_yaml" "$dst_yaml"
    stop_core_child
    reset_core_log
    SKIP_SYSTEM_IPV6_CHECK=1 "$mihomo_bin" -d "$BASE_DIR" -f "$dst_yaml" >>"$CORE_LOG" 2>&1 4>&- &
    CORE_PID=$!
  else
    local sb_bin src_json dst_json cand_json
    if ! sb_bin="$(find_bin sing-box)"; then
      if [ -z "$CORE_PID" ] || ! kill -0 "$CORE_PID" 2>/dev/null; then
        NEXT_START_AFTER=$((now_chk + 30))
      fi
      write_status "0" "sing-box" "0" "$want_gen" "sing-box binary not found in /opt/homebrew/bin or /usr/local/bin"
      return 1
    fi
    src_json="${CTL_DIR}/sing-box.json"
    dst_json="${RUNTIME_DIR}/sing-box.json"
    cand_json="${RUNTIME_DIR}/sing-box.json.cand"
    if [ ! -f "$src_json" ] || [ -L "$src_json" ] || [ ! -s "$src_json" ]; then
      if [ -n "$CORE_PID" ] && kill -0 "$CORE_PID" 2>/dev/null; then
        write_status "1" "${ACTIVE_ENGINE:-$want_eng}" "$CORE_PID" "${ACTIVE_GEN:-$want_gen}" "sing-box.json not found"
      else
        NEXT_START_AFTER=$((now_chk + 30))
        write_status "0" "sing-box" "0" "$want_gen" "sing-box.json not found"
      fi
      return 1
    fi
    install -m 600 -o root -g wheel "$src_json" "$cand_json"
    if ! "$sb_bin" check -c "$cand_json" -D "$BASE_DIR" >/dev/null 2>&1; then
      rm -f "$cand_json"
      if [ -n "$CORE_PID" ] && kill -0 "$CORE_PID" 2>/dev/null; then
        write_status "1" "${ACTIVE_ENGINE:-$want_eng}" "$CORE_PID" "${ACTIVE_GEN:-$want_gen}" "sing-box config validation failed"
      else
        NEXT_START_AFTER=$((now_chk + 30))
        write_status "0" "sing-box" "0" "$want_gen" "sing-box config validation failed"
      fi
      return 1
    fi
    mv -f "$cand_json" "$dst_json"
    stop_core_child
    reset_core_log
    "$sb_bin" run -c "$dst_json" -D "$BASE_DIR" >>"$CORE_LOG" 2>&1 4>&- &
    CORE_PID=$!
  fi

  CORE_START_TS="$(date +%s)"
  printf '%s\n' "$CORE_PID" > "$PID_FILE"
  kick_killswitch
  ACTIVE_ENGINE="$want_eng"
  ACTIVE_GEN="$want_gen"
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$CORE_PID" 2>/dev/null || break
    if utun_is_up; then
      break
    fi
    sleep 0.2
  done
  if ! kill -0 "$CORE_PID" 2>/dev/null; then
    wait "$CORE_PID" 2>/dev/null || true
    local err_msg
    err_msg="$(tail -n 12 "$CORE_LOG" 2>/dev/null | tr '\n' ' ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | cut -c1-400 || true)"
    [ -n "$err_msg" ] || err_msg="${want_eng} exited immediately after launch"
    CORE_PID=""
    CORE_START_TS=0
    rm -f "$PID_FILE"
    CRASH_STREAK=$((CRASH_STREAK + 1))
    case "$CRASH_STREAK" in
      1) NEXT_START_AFTER=$(( $(date +%s) + 5 )) ;;
      2) NEXT_START_AFTER=$(( $(date +%s) + 15 )) ;;
      *) NEXT_START_AFTER=$(( $(date +%s) + 30 )) ;;
    esac
    write_status "0" "$want_eng" "" "$want_gen" "$err_msg"
    kick_killswitch
    return 1
  fi
  NEXT_START_AFTER=0
  if [ -f "${BASE_DIR}/cache.db" ] && [ ! -L "${BASE_DIR}/cache.db" ]; then
    chmod 600 "${BASE_DIR}/cache.db" 2>/dev/null || true
  fi
  /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
  /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
  write_status "1" "$want_eng" "$CORE_PID" "$want_gen" ""
  kick_killswitch
}

reclaim_orphan_child
ensure_pipe
if [ -f "$DESIRED_FILE" ]; then
  init_snap="$(python3 - "$DESIRED_FILE" "$DESIRED_LOCK" <<'PYEOF' 2>/dev/null || true
import fcntl, json, os, stat, sys
desired_path, lock_path = sys.argv[1], sys.argv[2]
nofollow = getattr(os, "O_NOFOLLOW", 0)
fd = -1
try:
    fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | nofollow, 0o600)
    pst = os.lstat(os.path.dirname(lock_path))
    fst = os.fstat(fd)
    if not stat.S_ISREG(fst.st_mode):
        os.close(fd)
        fd = -1
    else:
        if pst.st_uid != 0 and (fst.st_uid != pst.st_uid or fst.st_gid != pst.st_gid):
            os.fchown(fd, pst.st_uid, pst.st_gid)
        os.fchmod(fd, 0o600)
        fcntl.flock(fd, fcntl.LOCK_SH)
except OSError:
    if fd >= 0:
        try:
            os.close(fd)
        except OSError:
            pass
    fd = -1
try:
    try:
        dfd = os.open(desired_path, os.O_RDONLY | nofollow)
    except OSError:
        dfd = -1
    if dfd >= 0:
        with os.fdopen(dfd, encoding="utf-8") as fh:
            if stat.S_ISREG(os.fstat(fh.fileno()).st_mode):
                raw = fh.read()
                d = json.loads(raw)
                sys.stdout.write(f"{int(d.get('resetKillswitch') or 0)}|{int(d.get('flushDnsNonce') or 0)}|{int(d.get('clearLogNonce') or 0)}\n{raw}x")
finally:
    if fd >= 0:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        os.close(fd)
PYEOF
)"
  if [ -n "$init_snap" ]; then
    init_nonces="${init_snap%%$'\n'*}"
    init_body="${init_snap#*$'\n'}"
    LAST_DESIRED="${init_body%x}"
    IFS='|' read -r _init_rst _init_fdns _init_clog <<< "$init_nonces"
    [ -n "$_init_rst" ] && LAST_RST="$_init_rst"
    [ -n "$_init_fdns" ] && LAST_FLUSH_DNS="$_init_fdns"
    [ -n "$_init_clog" ] && LAST_CLEAR_LOG="$_init_clog"
  fi
fi
reconcile || true
LOG_CHK_TICK=0

while true; do
  CUR_DESIRED=""
  if [ -f "$DESIRED_FILE" ] && [ ! -L "$DESIRED_FILE" ]; then
    IFS= read -r -d '' CUR_DESIRED < "$DESIRED_FILE" || true
  fi

  NEED_RECONCILE=0
  NOW_TS="$(date +%s)"
  if [ "$CUR_DESIRED" != "$LAST_DESIRED" ]; then
    LAST_DESIRED="$CUR_DESIRED"
    CRASH_STREAK=0
    NEXT_START_AFTER=0
    NEED_RECONCILE=1
  elif [ "${CAPTIVE_UNTIL:-0}" -gt 0 ] && [ "$NOW_TS" -ge "$CAPTIVE_UNTIL" ]; then
    NEED_RECONCILE=1
  elif [ -n "$CORE_PID" ] && ! kill -0 "$CORE_PID" 2>/dev/null; then
    wait "$CORE_PID" 2>/dev/null || true
    CORE_PID=""
    rm -f "$PID_FILE"
    if [ "${CORE_START_TS:-0}" -gt 0 ] && [ $((NOW_TS - CORE_START_TS)) -lt 30 ]; then
      ERR_MSG="$(tail -n 12 "$CORE_LOG" 2>/dev/null | tr '\n' ' ' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | cut -c1-400 || true)"
      [ -n "$ERR_MSG" ] || ERR_MSG="${ACTIVE_ENGINE:-sing-box} exited unexpectedly"
      CRASH_STREAK=$((CRASH_STREAK + 1))
      case "$CRASH_STREAK" in
        1) NEXT_START_AFTER=$((NOW_TS + 5)) ;;
        2) NEXT_START_AFTER=$((NOW_TS + 15)) ;;
        *) NEXT_START_AFTER=$((NOW_TS + 30)) ;;
      esac
      write_status "0" "${ACTIVE_ENGINE:-mihomo}" "" "${ACTIVE_GEN:-0}" "$ERR_MSG"
      kick_killswitch
    else
      CRASH_STREAK=0
      NEXT_START_AFTER=0
      NEED_RECONCILE=1
    fi
    CORE_START_TS=0
  elif [ -z "$CORE_PID" ] && [ "${NEXT_START_AFTER:-0}" -gt 0 ] && [ "$NOW_TS" -ge "$NEXT_START_AFTER" ]; then
    NEED_RECONCILE=1
  fi

  if [ -n "$CORE_PID" ] && [ "${CORE_START_TS:-0}" -gt 0 ] && [ $((NOW_TS - CORE_START_TS)) -ge 30 ]; then
    CRASH_STREAK=0
  fi

  if [ "$NEED_RECONCILE" = "1" ]; then
    reconcile || true
  fi

  if [ ! -p "$WAKE_PIPE" ]; then
    ensure_pipe
  fi
  LOG_CHK_TICK=$((LOG_CHK_TICK + 1))
  if [ -n "$CORE_PID" ] && [ $((LOG_CHK_TICK % 12)) -eq 0 ] && [ -f "$CORE_LOG" ]; then
    LOG_SZ="$(stat -f '%z' "$CORE_LOG" 2>/dev/null || echo 0)"
    if [ "${LOG_SZ:-0}" -gt 5242880 ] 2>/dev/null; then
      TMP_LOG="$(mktemp "${CORE_LOG}.XXXXXX" 2>/dev/null || true)"
      if [ -n "$TMP_LOG" ]; then
        chmod 600 "$TMP_LOG" 2>/dev/null || true
        if tail -c 262144 "$CORE_LOG" > "$TMP_LOG" 2>/dev/null; then
          chmod 600 "$CORE_LOG" 2>/dev/null || true
          : > "$CORE_LOG"
          cat "$TMP_LOG" >> "$CORE_LOG" 2>/dev/null || true
        else
          reset_core_log
        fi
        rm -f "$TMP_LOG"
      else
        reset_core_log
      fi
    fi
  fi
  if [ -n "$CORE_PID" ]; then
    WAIT_T=5
  else
    WAIT_T=60
  fi
  NOW_TS="$(date +%s)"
  if [ "${CAPTIVE_UNTIL:-0}" -gt 0 ]; then
    CAP_REM=$(( CAPTIVE_UNTIL - NOW_TS ))
    if [ "$CAP_REM" -le 0 ]; then
      WAIT_T=1
    elif [ "$CAP_REM" -lt "$WAIT_T" ]; then
      WAIT_T="$CAP_REM"
    fi
  fi
  if [ -z "$CORE_PID" ] && [ "${NEXT_START_AFTER:-0}" -gt 0 ]; then
    BO_REM=$(( NEXT_START_AFTER - NOW_TS ))
    if [ "$BO_REM" -le 0 ]; then
      WAIT_T=1
    elif [ "$BO_REM" -lt "$WAIT_T" ]; then
      WAIT_T="$BO_REM"
    fi
  fi
  if IFS= read -r -t "$WAIT_T" -u 4 _wake; then
    if [ -x /bin/zsh ]; then
      /bin/zsh -c 'n=0; while (( n < 512 )) && IFS= read -r -t 0.05 -u 4 _drain; do (( n++ )); done' 2>/dev/null || true
    fi
  fi
done
