#!/usr/bin/env bash
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# Unified idempotent installer for shytokryto v0.1.1:
#   - optional --with-deps: installs sing-box, mihomo & LuLu via Homebrew or GitHub Releases (SHA-256)
#   - optional --with-ks: installs root LaunchDaemons (sing-box/mihomo TUN + pf Kill Switch)
#   - builds & signs /Applications/shytokryto.app (works with Xcode CLT alone, no full Xcode needed)
#   - installs cli.py, diag.py, apply.py & ~/.local/bin/shytokryto
#   - configures ~/.zshrc PATH + aliases + HOMEBREW_FORBIDDEN_CASKS="lulu" (with backup)
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:$HOME/.local/bin:$PATH"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION_STR="$(tr -d ' \t\r\n' < "$ROOT/VERSION" 2>/dev/null || echo 0.1.1)"
SUPPORT="$HOME/Library/Application Support/shytokryto"
if [ -w /Applications ]; then
  APP="/Applications/shytokryto.app"
else
  APP="$HOME/Applications/shytokryto.app"
fi

WITH_DEPS=0
SKIP_KS=0

usage() {
  cat <<'EOF'
Usage: bash scripts/install.sh [--with-deps] [--with-ks | --no-ks] [-h|--help]

Options:
  --with-deps   Install missing runtime dependencies (sing-box, mihomo, LuLu via Homebrew or GitHub Releases)
  --with-ks     Install/update Core & Kill Switch LaunchDaemons (default)
  --no-ks       Skip system LaunchDaemon installation
  -h, --help    Show this help message and exit
EOF
}

for arg in "$@"; do
  case "$arg" in
    --with-deps) WITH_DEPS=1 ;;
    --with-ks)   SKIP_KS=0 ;;
    --no-ks)     SKIP_KS=1 ;;
    -h|--help)   usage; exit 0 ;;
    *)           echo "Unknown option: $arg" >&2; usage >&2; exit 1 ;;
  esac
done

LANG_VAL="${SHYTOKRYTO_LANG:-$(defaults read local.shytokryto.menubar shytokryto.lang 2>/dev/null || echo ru)}"
case "$LANG_VAL" in
  en|ru) ;;
  *) LANG_VAL="ru" ;;
esac
export SHYTOKRYTO_LANG="$LANG_VAL"

tr_msg() {
  case "$LANG_VAL" in
    en) printf '%s' "$2" ;;
    *)  printf '%s' "$1" ;;
  esac
}

if [ "$(uname -s)" != "Darwin" ]; then
  echo "$(tr_msg "[ОШИБКА] Поддерживается только macOS 15+ (Sequoia / Tahoe)." "[ERROR] Only macOS 15+ (Sequoia / Tahoe) is supported.")" >&2
  exit 1
fi
MACOS_VER="$(sw_vers -productVersion 2>/dev/null || printf '0')"
MACOS_MAJOR="${MACOS_VER%%.*}"
case "$MACOS_MAJOR" in
  ''|*[!0-9]*) MACOS_MAJOR=0 ;;
esac
if [ "$MACOS_MAJOR" -lt 15 ]; then
  echo "$(tr_msg "[ОШИБКА] Требуется macOS 15+ (обнаружена $MACOS_VER)." "[ERROR] Requires macOS 15+ (found $MACOS_VER).")" >&2
  exit 1
fi

find_real_python3() {
  local cand
  for cand in \
    /opt/homebrew/bin/python3 \
    /usr/local/bin/python3 \
    /Library/Frameworks/Python.framework/Versions/Current/bin/python3 \
    /Library/Frameworks/Python.framework/Versions/3.*/bin/python3
  do
    if [ -x "$cand" ] && "$cand" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  cand="$(command -v python3 2>/dev/null || true)"
  if [ -n "$cand" ] && [ "$cand" != "/usr/bin/python3" ] && [ -x "$cand" ]; then
    if "$cand" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
      printf '%s\n' "$cand"
      return 0
    fi
  fi
  if [ -x /usr/bin/python3 ] && (xcode-select -p >/dev/null 2>&1 || [ -d /Library/Developer/CommandLineTools/usr/bin ]); then
    if /usr/bin/python3 -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
      printf '%s\n' "/usr/bin/python3"
      return 0
    fi
  fi
  return 1
}

PYTHON_BIN="$(find_real_python3 || true)"
if [ -z "$PYTHON_BIN" ] && command -v brew >/dev/null 2>&1; then
  echo "$(tr_msg "[0/5] Устанавливаю Python 3 через Homebrew..." "[0/5] Installing Python 3 via Homebrew...")"
  HOMEBREW_NO_AUTO_UPDATE=1 brew install python >/dev/null 2>&1 || HOMEBREW_NO_AUTO_UPDATE=1 brew install python || true
  PYTHON_BIN="$(find_real_python3 || true)"
fi
if [ -z "$PYTHON_BIN" ]; then
  xcode-select --install >/dev/null 2>&1 || true
  echo "$(tr_msg "[ОШИБКА] Нужен рабочий Python 3.9+. Заверши установку Apple Command Line Tools (или brew install python) и повтори команду." "[ERROR] Working Python 3.9+ required. Finish Apple Command Line Tools install (or run brew install python) and re-run.")" >&2
  exit 1
fi

mkdir -p "$SUPPORT" "$HOME/.local/bin" "$HOME/Applications" "$HOME/Library/LaunchAgents"
chmod 700 "$SUPPORT"

if [ -d "$ROOT/.git" ] && [ -d "$ROOT/.githooks" ]; then
  git -C "$ROOT" config core.hooksPath .githooks 2>/dev/null || true
fi

if [ "$WITH_DEPS" -eq 1 ]; then
  echo "$(tr_msg "[0/5] Проверяю и устанавливаю зависимости (sing-box, mihomo, LuLu)..." "[0/5] Installing missing dependencies (sing-box, mihomo, LuLu)..." )"
  if command -v brew >/dev/null 2>&1; then
    for _pkg in mihomo sing-box; do
      if ! HOMEBREW_FORBIDDEN_FORMULAE="" brew list --formula "$_pkg" >/dev/null 2>&1 && ! command -v "$_pkg" >/dev/null 2>&1; then
        HOMEBREW_FORBIDDEN_FORMULAE="" brew install "$_pkg" || true
      fi
    done
    if [ ! -d "/Applications/LuLu.app" ] && [ ! -d "$HOME/Applications/LuLu.app" ]; then
      HOMEBREW_FORBIDDEN_CASKS="" brew install --cask lulu || true
    fi
    for _lulu_app in "/Applications/LuLu.app" "$HOME/Applications/LuLu.app"; do
      [ -d "$_lulu_app" ] && xattr -cr "$_lulu_app" 2>/dev/null || true
    done
  else
    echo "$(tr_msg "[0/5] Homebrew не найден — скачиваю ядра напрямую с GitHub Releases (SHA-256)..." "[0/5] Homebrew not found — installing cores directly from GitHub Releases (SHA-256)...")"
    "$PYTHON_BIN" "$ROOT/cli/shytokryto.py" update mihomo || true
    "$PYTHON_BIN" "$ROOT/cli/shytokryto.py" update sing-box || true
  fi
fi

if ! xcode-select -p >/dev/null 2>&1 && [ ! -d /Library/Developer/CommandLineTools/usr/bin ]; then
  xcode-select --install >/dev/null 2>&1 || true
  echo "$(tr_msg "[ОШИБКА] Xcode Command Line Tools не установлены. Нажми «Установить» в появившемся окне и повтори команду." "[ERROR] Xcode Command Line Tools not installed. Click Install in the dialog and re-run.")" >&2
  exit 1
fi

if ! command -v swiftc >/dev/null 2>&1; then
  echo "$(tr_msg "[ОШИБКА] swiftc не найден. Установи Xcode Command Line Tools: xcode-select --install" "[ERROR] swiftc not found. Run: xcode-select --install")" >&2
  exit 1
fi

echo "$(tr_msg "[1/5] Компилирую shytokryto.app v${VERSION_STR}..." "[1/5] Compiling shytokryto.app v${VERSION_STR}...")"
"$PYTHON_BIN" "$ROOT/scripts/build.py" --app

echo "$(tr_msg "[2/5] Устанавливаю CLI (shytokryto.py), диагностику (diag.py), базы правил и фоновую проверку..." "[2/5] Installing CLI (shytokryto.py), diagnostics (diag.py), rule-sets & healthcheck agent..." )"
install -m 755 "$ROOT/cli/apply.py" "$SUPPORT/apply.py"
install -m 755 "$ROOT/cli/shytokryto.py" "$SUPPORT/cli.py"
install -m 755 "$ROOT/cli/shytokryto_mcp.py" "$SUPPORT/shytokryto_mcp.py"
install -m 755 "$ROOT/cli/diag.py" "$SUPPORT/diag.py"
install -m 755 "$ROOT/cli/rules_sync.py" "$SUPPORT/rules_sync.py"
install -m 755 "$ROOT/vps/shytokryto-subgen.py" "$SUPPORT/subgen.py"
[ -f "$ROOT/cli/_common.py" ] && install -m 644 "$ROOT/cli/_common.py" "$SUPPORT/_common.py"
[ -f "$ROOT/vps/vps_ops.py" ] && install -m 644 "$ROOT/vps/vps_ops.py" "$SUPPORT/vps_ops.py"
[ -f "$ROOT/vps/99-shytokryto.conf" ] && install -m 644 "$ROOT/vps/99-shytokryto.conf" "$SUPPORT/99-shytokryto.conf"
[ -f "$ROOT/VERSION" ] && install -m 644 "$ROOT/VERSION" "$SUPPORT/VERSION"
"$PYTHON_BIN" "$SUPPORT/cli.py" diag --fix fix_cli_mcp --json >/dev/null 2>&1 || ln -sf "$SUPPORT/cli.py" "$HOME/.local/bin/shytokryto"
"$PYTHON_BIN" "$SUPPORT/rules_sync.py" --offline >/dev/null 2>&1 || true

DAEMONS_UP_TO_DATE=0
if [ -f /Library/LaunchDaemons/local.shytokryto.core.plist ] \
   && [ -f /Library/LaunchDaemons/local.shytokryto.killswitch.plist ] \
   && cmp -s "$ROOT/macos/daemons/shytokryto-cored.sh" /usr/local/bin/shytokryto-cored.sh \
   && cmp -s "$ROOT/macos/daemons/shytokryto-killswitch.sh" /usr/local/bin/shytokryto-killswitch.sh \
   && cmp -s "$ROOT/macos/daemons/pf.shytokryto-killswitch.conf" /etc/pf.shytokryto-killswitch.conf \
   && cmp -s "$ROOT/macos/daemons/local.shytokryto.core.plist" /Library/LaunchDaemons/local.shytokryto.core.plist \
   && cmp -s "$ROOT/macos/daemons/local.shytokryto.killswitch.plist" /Library/LaunchDaemons/local.shytokryto.killswitch.plist \
   && pgrep -f shytokryto-killswitch.sh >/dev/null 2>&1 \
   && "$PYTHON_BIN" -c 'import os,sys; fd=os.open("/var/db/shytokryto/ctl/wakeup.pipe", os.O_WRONLY|os.O_NONBLOCK); os.close(fd)' 2>/dev/null; then
  DAEMONS_UP_TO_DATE=1
fi

if [ "$SKIP_KS" -eq 1 ]; then
  echo "$(tr_msg "[3/5] Пропуск установки служб (--no-ks)." "[3/5] Skipping system daemons (--no-ks).")"
elif [ "$DAEMONS_UP_TO_DATE" -eq 1 ]; then
  echo "$(tr_msg "[3/5] Фоновые службы ядра и Kill Switch уже установлены и активны." "[3/5] Core & Kill Switch daemons are already up-to-date and active.")"
elif sudo -n true 2>/dev/null; then
  echo "$(tr_msg "[3/5] Устанавливаю фоновые службы ядра и Kill Switch..." "[3/5] Installing Core & Kill Switch daemons...")"
  sudo SHYTOKRYTO_OWNER="$USER" SHYTOKRYTO_LANG="$LANG_VAL" bash "$ROOT/macos/daemons/install.sh"
else
  echo "$(tr_msg "[3/5] Запрашиваю Touch ID / пароль для установки фоновых служб и Kill Switch..." "[3/5] Requesting Touch ID / password to install Core & Kill Switch daemons...")"
  ADMIN_CMD="$("$PYTHON_BIN" -c 'import shlex, sys; print(f"SHYTOKRYTO_OWNER={shlex.quote(sys.argv[1])} SHYTOKRYTO_LANG={shlex.quote(sys.argv[2])} /bin/bash {shlex.quote(sys.argv[3])}")' "$USER" "$LANG_VAL" "$ROOT/macos/daemons/install.sh")"
  osascript - "$ADMIN_CMD" <<'OSA_EOF' || echo "$(tr_msg "[WARN] Службы не обновлены — их можно переустановить в разделе «Настройки → Фоновые службы»." "[WARN] Daemons skipped — reinstall them in Settings → Background Daemons.")"
on run argv
  do shell script (item 1 of argv) with administrator privileges
end run
OSA_EOF
fi

echo "$(tr_msg "[4/5] Обновляю PATH, блок алиасов и защиту обновлений в ~/.zshrc (с бэкапом)..." "[4/5] Updating PATH, aliases and update locks in ~/.zshrc (with backup)...")"
touch "$HOME/.zshrc"
if [ ! -f "$HOME/.zshrc.shytokryto.bak" ]; then
  cp "$HOME/.zshrc" "$HOME/.zshrc.shytokryto.bak"
fi
"$PYTHON_BIN" - "$HOME/.zshrc" <<'ZSHRC_EOF'
import os, pathlib, re, sys
zp = pathlib.Path(sys.argv[1])
txt = zp.read_text(encoding="utf-8", errors="ignore") if zp.exists() else ""
for m_start, m_end in (
    ("# === CLASH-MI-ER ALIASES ===", "# === END CLASH-MI-ER ALIASES ==="),
    ("# === SHYTOKRYTO ALIASES ===", "# === END SHYTOKRYTO ALIASES ==="),
):
    txt = re.sub(
        rf"(?ms)\n*{re.escape(m_start)}.*?{re.escape(m_end)}\n*",
        "\n",
        txt,
    )
txt = txt.rstrip()
block = """# === SHYTOKRYTO ALIASES ===
export PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:$HOME/.local/bin:$PATH"
export HOMEBREW_FORBIDDEN_CASKS="lulu"
export HOMEBREW_FORBIDDEN_FORMULAE="sing-box mihomo"
alias shytokryto='"$HOME/.local/bin/shytokryto"'
alias sb-on='shytokryto on'
alias sb-off='shytokryto off'
alias sb-status='shytokryto status'
alias sb-apply='shytokryto apply'
alias lulu-on='open -a LuLu'
alias ks-on='shytokryto ks on'
alias ks-off='shytokryto ks off'
alias net-on='shytokryto on'
alias net-off='shytokryto off --all'
alias net-status='shytokryto status'
# === END SHYTOKRYTO ALIASES ==="""
out = (txt + "\n\n" + block + "\n") if txt else (block + "\n")
tmp = zp.with_name(f".{zp.name}.{os.getpid()}.tmp")
tmp.write_text(out, encoding="utf-8")
os.replace(tmp, zp)
ZSHRC_EOF

if command -v brew >/dev/null 2>&1; then
  for pkg in sing-box mihomo; do
    if HOMEBREW_FORBIDDEN_FORMULAE="" brew list --formula "$pkg" >/dev/null 2>&1; then
      HOMEBREW_FORBIDDEN_FORMULAE="" brew pin "$pkg" >/dev/null 2>&1 || true
    fi
  done
fi

echo "$(tr_msg "[5/5] Запускаю shytokryto.app..." "[5/5] Launching shytokryto.app...")"
# Never launch while an old app process still lives in memory: it would re-save
# config_state.json in its old format. Quit by bundle id and wait for exit.
wait_app_exit() {
  local tries="$1"
  while [ "$tries" -gt 0 ]; do
    pgrep -x shytokryto >/dev/null 2>&1 || return 0
    sleep 0.25
    tries=$((tries - 1))
  done
  ! pgrep -x shytokryto >/dev/null 2>&1
}
if pgrep -x shytokryto >/dev/null 2>&1; then
  osascript -e 'if application id "local.shytokryto.menubar" is running then tell application id "local.shytokryto.menubar" to quit' >/dev/null 2>&1 || true
  if ! wait_app_exit 32; then
    pkill -x shytokryto >/dev/null 2>&1 || true
    if ! wait_app_exit 8; then
      pkill -9 -x shytokryto >/dev/null 2>&1 || true
      wait_app_exit 8 || true
    fi
  fi
fi
if [ "$APP" = "/Applications/shytokryto.app" ] && [ -d "$HOME/Applications/shytokryto.app" ]; then
  rm -rf "$HOME/Applications/shytokryto.app"
fi
# Schema v2 migration while the app is stopped (secrets -> secrets_runtime.json 0600, never printed).
SHYTOKRYTO_REPO="$ROOT" "$PYTHON_BIN" "$SUPPORT/cli.py" migrate >/dev/null 2>&1 || true
HEALTH_PLIST="$HOME/Library/LaunchAgents/local.shytokryto.healthcheck.plist"
if [ -f "$ROOT/macos/daemons/local.shytokryto.healthcheck.plist" ]; then
  install -m 644 "$ROOT/macos/daemons/local.shytokryto.healthcheck.plist" "$HEALTH_PLIST"
  launchctl bootout "gui/$(id -u)/local.shytokryto.healthcheck" >/dev/null 2>&1 || true
  launchctl bootstrap "gui/$(id -u)" "$HEALTH_PLIST" >/dev/null 2>&1 || true
fi
open "$APP"
nohup "$PYTHON_BIN" "$SUPPORT/rules_sync.py" >/dev/null 2>&1 &
echo "$(tr_msg "[ГОТОВО] shytokryto.app v${VERSION_STR}, CLI shytokryto и алиасы установлены (откат ~/.zshrc: cp ~/.zshrc.shytokryto.bak ~/.zshrc)." "[DONE] shytokryto.app v${VERSION_STR}, shytokryto CLI and aliases installed (rollback ~/.zshrc: cp ~/.zshrc.shytokryto.bak ~/.zshrc).")"
