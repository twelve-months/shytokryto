#!/usr/bin/env bash
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# Idempotent installer for shytokryto macOS system daemons:
#   1) local.shytokryto.core       — headless sing-box / mihomo root supervisor (0 GUI popups)
#   2) local.shytokryto.killswitch — isolated PF sub-anchor Kill Switch (~50ms route -n monitor)
#
# Rollback:
#   sudo launchctl bootout system/local.shytokryto.core || true
#   sudo launchctl bootout system/local.shytokryto.killswitch || true
#   sudo pfctl -a com.apple/shytokryto -F all || true
#   sudo rm -f /Library/LaunchDaemons/local.shytokryto.{core,killswitch}.plist \
#              /usr/local/bin/shytokryto-{cored,killswitch}.sh /etc/pf.shytokryto-killswitch.conf
set -euo pipefail
export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:/usr/bin:/bin:/usr/sbin:/sbin"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ "$(id -u)" -ne 0 ]; then
  exec sudo SHYTOKRYTO_LANG="${SHYTOKRYTO_LANG:-}" SHYTOKRYTO_OWNER="${SHYTOKRYTO_OWNER:-${USER:-}}" bash "$0" "$@"
fi

OWNER_USER="${SHYTOKRYTO_OWNER:-${SUDO_USER:-$(stat -f '%Su' /dev/console 2>/dev/null || echo root)}}"
if ! id "$OWNER_USER" >/dev/null 2>&1; then
  OWNER_USER="root"
fi

LANG_VAL="${SHYTOKRYTO_LANG:-}"
if [ -z "$LANG_VAL" ] && [ "$OWNER_USER" != "root" ]; then
  LANG_VAL="$(sudo -u "$OWNER_USER" defaults read local.shytokryto.menubar shytokryto.lang 2>/dev/null || echo ru)"
fi
case "$LANG_VAL" in
  en|ru) ;;
  *) LANG_VAL="ru" ;;
esac

tr_msg() {
  case "$LANG_VAL" in
    en) printf '%s\n' "$2" ;;
    *)  printf '%s\n' "$1" ;;
  esac
}

tr_msg "=== Установка системных служб shytokryto (sing-box / mihomo + Kill Switch) ===" "=== Installing shytokryto system daemons (sing-box / mihomo + Kill Switch) ==="

# Clean up legacy clash-watchdog service if present
launchctl bootout system/local.clash.watchdog 2>/dev/null || true
rm -f /Library/LaunchDaemons/local.clash.watchdog.plist \
      /usr/local/bin/clash-watchdog.sh \
      /etc/pf.clash-freeze.conf \
      /var/db/clash-watchdog.disabled \
      /var/run/clash-watchdog.frozen \
      /var/run/clash-watchdog.armed \
      /var/run/clash-watchdog.reset \
      /var/run/clash-watchdog.pipe

mkdir -p /usr/local/bin /var/db/shytokryto/runtime /var/db/shytokryto/ctl
chmod 755 /var/db/shytokryto
chmod 700 /var/db/shytokryto/runtime
chown "${OWNER_USER}:wheel" /var/db/shytokryto/ctl
chmod 700 /var/db/shytokryto/ctl
touch /var/db/shytokryto/ctl/desired.lock
chown "${OWNER_USER}:wheel" /var/db/shytokryto/ctl/desired.lock
chmod 600 /var/db/shytokryto/ctl/desired.lock

# Seed control directory from user's Application Support if already generated
if [ "$OWNER_USER" != "root" ]; then
  USER_HOME="$(dscl . -read "/Users/${OWNER_USER}" NFSHomeDirectory 2>/dev/null | awk '{sub(/^NFSHomeDirectory:[[:space:]]*/, ""); print; exit}' || echo "/Users/${OWNER_USER}")"
  APP_SUP="${USER_HOME}/Library/Application Support/shytokryto"
  for f in sing-box.json mihomo.yaml desired.json; do
    if [ -f "${APP_SUP}/${f}" ] && [ ! -L "${APP_SUP}/${f}" ] && [ -s "${APP_SUP}/${f}" ] && [ ! -s "/var/db/shytokryto/ctl/${f}" ]; then
      install -m 600 -o "$OWNER_USER" -g wheel "${APP_SUP}/${f}" "/var/db/shytokryto/ctl/${f}"
    fi
  done
  if [ -d "${APP_SUP}/rules" ]; then
    mkdir -p /var/db/shytokryto/ctl/rules
    chown "${OWNER_USER}:wheel" /var/db/shytokryto/ctl/rules
    chmod 700 /var/db/shytokryto/ctl/rules
    for rf in "${APP_SUP}/rules/"*.mrs "${APP_SUP}/rules/"*.srs "${APP_SUP}/rules/"*.yaml; do
      [ -f "$rf" ] || continue
      [ -s "/var/db/shytokryto/ctl/rules/$(basename "$rf")" ] && continue
      install -m 600 -o "$OWNER_USER" -g wheel "$rf" "/var/db/shytokryto/ctl/rules/$(basename "$rf")"
    done
  fi
fi

install -m 644 -o root -g wheel "$DIR/pf.shytokryto-killswitch.conf" /etc/pf.shytokryto-killswitch.conf
install -m 755 -o root -g wheel "$DIR/shytokryto-killswitch.sh" /usr/local/bin/shytokryto-killswitch.sh
install -m 755 -o root -g wheel "$DIR/shytokryto-cored.sh" /usr/local/bin/shytokryto-cored.sh
install -m 644 -o root -g wheel "$DIR/local.shytokryto.killswitch.plist" /Library/LaunchDaemons/local.shytokryto.killswitch.plist
install -m 644 -o root -g wheel "$DIR/local.shytokryto.core.plist" /Library/LaunchDaemons/local.shytokryto.core.plist

bootout_daemon() {
  local label="$1"
  launchctl bootout "system/${label}" 2>/dev/null || true
  local i=0
  while [ "$i" -lt 35 ]; do
    if ! launchctl print "system/${label}" >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
    i=$((i + 1))
  done
}

bootout_daemon "local.shytokryto.killswitch"

if [ -f /var/run/shytokryto-killswitch.frozen ] \
   || [ -e /var/run/shytokryto-pf.token ] \
   || [ -n "$(pfctl -a com.apple/shytokryto -sr 2>/dev/null || true)" ]; then
  pfctl -a com.apple/shytokryto -F all >/dev/null 2>&1 || true
  if [ -s /var/run/shytokryto-pf.token ]; then
    pf_tok="$(tr -cd '0-9' < /var/run/shytokryto-pf.token 2>/dev/null || true)"
    if [ -n "$pf_tok" ]; then
      pfctl -X "$pf_tok" >/dev/null 2>&1 || true
    fi
  fi
fi

rm -f /var/run/shytokryto-intentional-off /var/run/shytokryto-killswitch.frozen /var/run/shytokryto-pf.token
if [ -f /var/db/shytokryto/ctl/desired.json ] && [ ! -L /var/db/shytokryto/ctl/desired.json ] && python3 -c 'import json,os,stat,sys; p="/var/db/shytokryto/ctl/desired.json"; fd=os.open(p,os.O_RDONLY|getattr(os,"O_NOFOLLOW",0)); st=os.fstat(fd); assert stat.S_ISREG(st.st_mode); d=json.loads(os.read(fd, 65536)); os.close(fd); sys.exit(0 if d.get("killswitchDisabled") else 1)' 2>/dev/null; then
  touch /var/db/shytokryto-killswitch.disabled
else
  rm -f /var/db/shytokryto-killswitch.disabled
fi

reload_daemon() {
  local label="$1"
  local plist="$2"
  bootout_daemon "$label"
  launchctl enable "system/${label}" 2>/dev/null || true
  if ! launchctl bootstrap system "$plist" 2>/dev/null; then
    sleep 0.5
    launchctl bootstrap system "$plist"
  fi
  launchctl kickstart "system/${label}" 2>/dev/null || true
}

reload_daemon "local.shytokryto.killswitch" "/Library/LaunchDaemons/local.shytokryto.killswitch.plist"
reload_daemon "local.shytokryto.core" "/Library/LaunchDaemons/local.shytokryto.core.plist"

# Wait up to 3s for shytokryto-cored.sh to initialize its control FIFO
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -p /var/db/shytokryto/ctl/wakeup.pipe ] && break
  sleep 0.3
done

tr_msg "[OK] Службы local.shytokryto.core и local.shytokryto.killswitch установлены и запущены!" "[OK] Daemons local.shytokryto.core and local.shytokryto.killswitch installed and running!"
