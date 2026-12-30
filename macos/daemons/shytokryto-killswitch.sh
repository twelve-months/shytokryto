#!/bin/bash
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# Event-driven macOS Kill Switch (~50 ms via `route -n monitor`).
# - 0 idle process forks (60s blocking read on FIFO; 1s while frozen with live core child)
# - Docker/VM-safe utun parser (checks `utun[0-9]+` specifically)
# - Isolated PF sub-anchor `com.apple/shytokryto` + token refcount (`pfctl -E` / `-X`)
# - Two-tier Strict Lockdown:
#     * bootstrap mode (VPN enabled / core child alive): permits `user root` for tunnel
#       handshake while blocking non-root LAN/ULA DNS (53/853) before LAN pass rules.
#     * strict offline mode (VPN intentionally OFF / stopped): blocks LAN/ULA DNS (53/853)
#       for ALL users and omits the broad `user root` pass rule.
#   Pure DIRECT bypasses require disabling Kill Switch (`/var/db/shytokryto-killswitch.disabled`)
#   or activating the timed Captive Wi-Fi pause (`/var/run/shytokryto-captive-until`).

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

FROZEN=0
FROZEN_MODE=""
ANCHOR="com.apple/shytokryto"
PIPE=/var/run/shytokryto-killswitch.pipe
TOKEN_FILE=/var/run/shytokryto-pf.token
FROZEN_FILE=/var/run/shytokryto-killswitch.frozen
ARMED_FILE=/var/run/shytokryto-killswitch.armed
RESET_FILE=/var/run/shytokryto-killswitch.reset
DISABLED_FILE=/var/db/shytokryto-killswitch.disabled
CAPTIVE_FILE=/var/run/shytokryto-captive-until
DESIRED_FILE=/var/db/shytokryto/ctl/desired.json
DESIRED_LOCK=/var/db/shytokryto/ctl/desired.lock
CORE_PID_FILE=/var/run/shytokryto-cored-child.pid
PF_CONF=/etc/pf.shytokryto-killswitch.conf
MON_PID=""
LAST_DESIRED_RAW=""
LAST_DESIRED_EN=0

pf_is_dirty() {
  [ "$FROZEN" = "1" ] || [ -f "$FROZEN_FILE" ] || [ -s "$TOKEN_FILE" ] || [ -n "$(pfctl -a "$ANCHOR" -sr 2>/dev/null)" ]
}

emit_offline_pf_rules() {
  cat <<'EOF'
pass out quick on lo0 all no state
pass out quick inet proto udp from any port 68 to any port 67 keep state
pass out quick inet6 proto udp from any port 546 to any port 547 keep state
block return out quick inet proto { tcp, udp } from any to { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 } port { 53, 853 }
block return out quick inet6 proto { tcp, udp } from any to { fe80::/10, fc00::/7 } port { 53, 853 }
pass out quick to { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255/32 } keep state
pass out quick to { ::1/128, fe80::/10, fc00::/7, ff00::/8 } keep state
pass out quick proto udp to any port 123 user _timed keep state
block return out quick all
EOF
}

core_child_alive() {
  local cpid=""
  [ -s "$CORE_PID_FILE" ] || return 1
  IFS= read -r cpid < "$CORE_PID_FILE" 2>/dev/null || return 1
  cpid="${cpid//[^0-9]/}"
  [ -n "$cpid" ] && kill -0 "$cpid" 2>/dev/null
}

desired_tunnel_enabled() {
  if [ ! -f "$DESIRED_FILE" ] || [ -L "$DESIRED_FILE" ]; then
    LAST_DESIRED_RAW=""
    LAST_DESIRED_EN=0
    return 1
  fi
  local cur_raw=""
  IFS= read -r -d '' cur_raw < "$DESIRED_FILE" || true
  if [ "$cur_raw" != "$LAST_DESIRED_RAW" ]; then
    LAST_DESIRED_RAW="$cur_raw"
    if python3 - "$DESIRED_FILE" "$DESIRED_LOCK" <<'PYEOF' 2>/dev/null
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
    dfd = os.open(desired_path, os.O_RDONLY | nofollow)
    with os.fdopen(dfd, encoding="utf-8") as fh:
        if not stat.S_ISREG(os.fstat(fh.fileno()).st_mode):
            raise SystemExit(1)
        d = json.load(fh)
    raise SystemExit(0 if d.get("enabled") else 1)
finally:
    if fd >= 0:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        os.close(fd)
PYEOF
    then
      LAST_DESIRED_EN=1
    else
      LAST_DESIRED_EN=0
    fi
  fi
  [ "$LAST_DESIRED_EN" = "1" ]
}

desired_lockdown_mode() {
  if desired_tunnel_enabled && core_child_alive; then
    printf 'bootstrap'
  else
    printf 'offline'
  fi
}

kill_external_states() {
  # Drop active external IPv4/IPv6 (and DNS-only LAN) PF states without killing lo0, LAN SSH, or Docker.
  python3 - <<'PYEOF' 2>/dev/null || true
import ipaddress, re, subprocess, time

LAN_NETS = [
    ipaddress.ip_network("127.0.0.0/8"),
    ipaddress.ip_network("10.0.0.0/8"),
    ipaddress.ip_network("172.16.0.0/12"),
    ipaddress.ip_network("192.168.0.0/16"),
    ipaddress.ip_network("169.254.0.0/16"),
    ipaddress.ip_network("224.0.0.0/4"),
    ipaddress.ip_network("255.255.255.255/32"),
    ipaddress.ip_network("::1/128"),
    ipaddress.ip_network("fe80::/10"),
    ipaddress.ip_network("fc00::/7"),
    ipaddress.ip_network("ff00::/8"),
]

def split_ep(ep: str):
    ep = ep.strip().strip("()")
    m6b = re.match(r"^([^\[\]]+)\[(\d+)\]$", ep)
    if m6b:
        return m6b.group(1), int(m6b.group(2))
    m4 = re.match(r"^(\d+\.\d+\.\d+\.\d+):(\d+)$", ep)
    if m4:
        return m4.group(1), int(m4.group(2))
    m6c = re.match(r"^([0-9a-fA-F:]+(?:%[^:\[\]]+)?):(\d+)$", ep)
    if m6c and m6c.group(1).count(":") >= 2:
        return m6c.group(1), int(m6c.group(2))
    return ep, None

def is_lan_or_local(addr: str) -> bool:
    try:
        ip = ipaddress.ip_address(addr.split("%", 1)[0])
    except ValueError:
        return True
    return any(ip in n for n in LAN_NETS)

st_res = subprocess.run(["pfctl", "-s", "states"], text=True, capture_output=True, timeout=3)
targets = set()

for raw in (st_res.stdout or "").splitlines():
    m = re.search(r"(\S+)\s+(?:\([^)]+\)\s+)?(->|<-)\s+(\S+)", raw)
    if not m:
        continue
    left_ip, left_port = split_ep(m.group(1))
    right_ip, right_port = split_ep(m.group(3))
    try:
        l_obj = ipaddress.ip_address(left_ip.split("%", 1)[0])
        r_obj = ipaddress.ip_address(right_ip.split("%", 1)[0])
    except ValueError:
        continue
    if l_obj.is_loopback or r_obj.is_loopback:
        continue
    if not is_lan_or_local(left_ip) or not is_lan_or_local(right_ip) or (left_port in (53, 853)) or (right_port in (53, 853)):
        targets.add((left_ip, right_ip))
        targets.add((right_ip, left_ip))

deadline = time.monotonic() + 4.0
for a_ip, b_ip in sorted(targets):
    if time.monotonic() >= deadline:
        break
    try:
        subprocess.run(["pfctl", "-k", a_ip, "-k", b_ip], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=1.5)
    except subprocess.TimeoutExpired:
        break
PYEOF
}

freeze_pf() {
  local mode="${1:-offline}"
  local prev_frozen="$FROZEN"
  local prev_mode="$FROZEN_MODE"

  if ! pfctl -sr 2>/dev/null | grep -q 'anchor "com.apple/\*"'; then
    pfctl -f /etc/pf.conf >/dev/null 2>&1 || true
  fi
  if [ "$mode" = "bootstrap" ] && [ -s "$PF_CONF" ]; then
    if ! pfctl -a "$ANCHOR" -f "$PF_CONF" >/dev/null 2>&1; then
      emit_offline_pf_rules | pfctl -a "$ANCHOR" -f - >/dev/null 2>&1 || true
      mode="offline"
    fi
  else
    emit_offline_pf_rules | pfctl -a "$ANCHOR" -f - >/dev/null 2>&1 || true
    mode="offline"
  fi
  if [ ! -s "$TOKEN_FILE" ] || ! pfctl -s info 2>/dev/null | grep -q "Status: Enabled"; then
    local tok
    tok="$(pfctl -E 2>&1 | awk -F': ' '/Token/{gsub(/[^0-9]/, "", $2); print $2; exit}')"
    if [ -n "$tok" ]; then
      printf '%s\n' "$tok" > "$TOKEN_FILE"
    fi
    if ! pfctl -s info 2>/dev/null | grep -q "Status: Enabled"; then
      pfctl -e >/dev/null 2>&1 || true
    fi
  fi
  if [ "$prev_frozen" = "0" ] || [ "$prev_mode" != "$mode" ]; then
    kill_external_states
  fi
  touch "$FROZEN_FILE"
  FROZEN=1
  FROZEN_MODE="$mode"
}

unfreeze_pf() {
  local was_frozen="$FROZEN"
  if [ -f "$FROZEN_FILE" ] || [ -n "$(pfctl -a "$ANCHOR" -sr 2>/dev/null)" ]; then
    was_frozen=1
  fi
  pfctl -a "$ANCHOR" -F all >/dev/null 2>&1 || true
  if [ -e "$TOKEN_FILE" ]; then
    local tok
    tok="$(tr -cd '0-9' < "$TOKEN_FILE" 2>/dev/null || true)"
    if [ -n "$tok" ]; then
      pfctl -X "$tok" >/dev/null 2>&1 || true
    fi
    rm -f "$TOKEN_FILE"
  fi
  rm -f "$FROZEN_FILE"
  FROZEN=0
  FROZEN_MODE=""
  if [ "$was_frozen" = "1" ]; then
    /usr/bin/dscacheutil -flushcache >/dev/null 2>&1 || true
    /usr/bin/killall -HUP mDNSResponder >/dev/null 2>&1 || true
  fi
}

cleanup() {
  exec 3>&- 2>/dev/null || true
  if [ -n "$MON_PID" ]; then
    kill "$MON_PID" 2>/dev/null || true
    wait "$MON_PID" 2>/dev/null || true
  fi
  rm -f "$PIPE"
}
trap cleanup EXIT
trap 'exit 0' INT TERM

start_monitor() {
  if [ -n "$MON_PID" ]; then
    kill "$MON_PID" 2>/dev/null || true
    wait "$MON_PID" 2>/dev/null || true
  fi
  if [ ! -p "$PIPE" ]; then
    rm -f "$PIPE" && mkfifo -m 600 "$PIPE"
  else
    chmod 600 "$PIPE" 2>/dev/null || true
  fi
  exec 3<>"$PIPE"
  (
    rp=""
    trap '[ -n "$rp" ] && kill "$rp" 2>/dev/null || true' EXIT INT TERM
    route -n monitor 2>/dev/null &
    rp=$!
    wait "$rp" 2>/dev/null || true
    printf 'monitor_exit\n'
  ) > "$PIPE" 3>&- &
  MON_PID=$!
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

core_is_configured() {
  [ -f /var/db/shytokryto/ctl/desired.json ] && {
    [ -s /var/db/shytokryto/ctl/sing-box.json ] || [ -s /var/db/shytokryto/ctl/mihomo.yaml ]
  }
}

reconcile_ks() {
  WAIT_SECS=60
  CAPTIVE_ACTIVE=0

  if [ -f "$CAPTIVE_FILE" ]; then
    UNTIL_TS=""
    IFS= read -r UNTIL_TS < "$CAPTIVE_FILE" || true
    UNTIL_TS="${UNTIL_TS//[^0-9]/}"
    NOW_TS="$(date +%s)"
    if [ -n "$UNTIL_TS" ] && [ "$NOW_TS" -lt "$UNTIL_TS" ]; then
      CAPTIVE_ACTIVE=1
      REM=$(( UNTIL_TS - NOW_TS ))
      if [ "$REM" -lt "$WAIT_SECS" ]; then
        WAIT_SECS="$REM"
      fi
    else
      rm -f "$CAPTIVE_FILE"
    fi
  fi

  if [ -f "$DISABLED_FILE" ] || [ "$CAPTIVE_ACTIVE" = "1" ] || ! core_is_configured; then
    rm -f "$ARMED_FILE" "$RESET_FILE"
    if pf_is_dirty; then
      unfreeze_pf
    fi
  else
    local want_mode
    want_mode="$(desired_lockdown_mode)"
    if [ -f "$RESET_FILE" ]; then
      rm -f "$RESET_FILE"
      if utun_is_up; then
        touch "$ARMED_FILE"
        if pf_is_dirty; then
          unfreeze_pf
        fi
      else
        rm -f "$ARMED_FILE"
        freeze_pf "$want_mode"
      fi
    elif utun_is_up; then
      touch "$ARMED_FILE"
      if pf_is_dirty; then
        unfreeze_pf
      fi
    else
      rm -f "$ARMED_FILE"
      if [ "$FROZEN" = "0" ] || [ "$FROZEN_MODE" != "$want_mode" ] || [ ! -f "$FROZEN_FILE" ] || [ -z "$(pfctl -a "$ANCHOR" -sr 2>/dev/null)" ]; then
        freeze_pf "$want_mode"
      fi
    fi
  fi

  if [ "$FROZEN" = "1" ]; then
    if [ -s /var/run/shytokryto-cored-child.pid ] && core_child_alive; then
      WAIT_SECS=1
    elif [ "$WAIT_SECS" -gt 10 ]; then
      WAIT_SECS=10
    fi
  fi
}

start_monitor
reconcile_ks

while true; do
  if ! kill -0 "$MON_PID" 2>/dev/null; then
    sleep 1
    start_monitor
  else
    _ev=""
    if IFS= read -r -t "$WAIT_SECS" -u 3 _ev; then
      if [ "$_ev" = "monitor_exit" ]; then
        start_monitor
      elif [ -x /bin/zsh ]; then
        # Coalesce burst routing events via macOS /bin/zsh fractional timeout (bash 3.2 lacks float/0s read -t)
        /bin/zsh -c 'n=0; while (( n < 512 )) && IFS= read -r -t 0.05 -u 3 _drain; do (( n++ )); done' 2>/dev/null || true
      fi
    fi
  fi
  reconcile_ks
done
