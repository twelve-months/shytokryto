#!/usr/bin/env bash
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# Checks (and optionally installs) macOS dependencies for shytokryto v0.1.4:
# Xcode CLT (swiftc), Homebrew, sing-box, mihomo, LuLu, Core & Kill Switch LaunchDaemons.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SUPPORT="$HOME/Library/Application Support/shytokryto"
INSTALL_MODE=0
if [ "${1:-}" = "--install" ]; then
  INSTALL_MODE=1
fi

LANG_VAL="${SHYTOKRYTO_LANG:-$(defaults read local.shytokryto.menubar shytokryto.lang 2>/dev/null || echo ru)}"
case "$LANG_VAL" in
  en|ru) ;;
  *) LANG_VAL="ru" ;;
esac

tr_msg() {
  case "$LANG_VAL" in
    en) printf '%s' "$2" ;;
    *)  printf '%s' "$1" ;;
  esac
}

ok()   { printf "  [OK]   %s\n" "$1"; }
warn() { printf "  [WARN] %s\n" "$1"; }
miss() { printf "  [MISS] %s\n" "$1"; }

ver_ge() {
  local v1="$1" v2="$2"
  local m1 n1 m2 n2
  m1="${v1%%.*}"
  n1="${v1#*.}"; n1="${n1%%.*}"
  m2="${v2%%.*}"
  n2="${v2#*.}"; n2="${n2%%.*}"
  m1="${m1//[^0-9]/}"; n1="${n1//[^0-9]/}"
  m2="${m2//[^0-9]/}"; n2="${n2//[^0-9]/}"
  [ -n "$m1" ] && [ -n "$n1" ] || return 1
  [ "$m1" -gt "$m2" ] || { [ "$m1" -eq "$m2" ] && [ "$n1" -ge "$n2" ]; }
}

echo "$(tr_msg "=== shytokryto · Проверка зависимостей ===" "=== shytokryto · Dependency Check ===")"
MISSING=0

# 1. Toolchain
if command -v swiftc >/dev/null 2>&1; then
  ok "swiftc ($(swiftc --version 2>&1 | head -n 1))"
else
  miss "swiftc (Xcode Command Line Tools: xcode-select --install)"
  MISSING=1
  if [ "$INSTALL_MODE" -eq 1 ]; then
    xcode-select --install || true
  fi
fi

for cmd in python3 brew; do
  if command -v "$cmd" >/dev/null 2>&1; then
    ok "$cmd ($(command -v "$cmd"))"
  else
    miss "$cmd"
    MISSING=1
  fi
done

for opt in mise shellcheck gitleaks ruff; do
  if command -v "$opt" >/dev/null 2>&1; then
    ok "$opt ($(command -v "$opt"))"
  else
    warn "$opt $(tr_msg "не найден (опционально для разработки: brew install $opt)" "not found (optional dev tool: brew install $opt)")"
    if [ "$INSTALL_MODE" -eq 1 ] && command -v brew >/dev/null 2>&1; then
      brew install "$opt" || true
    fi
  fi
done

# 2. Core VPN Engines (mihomo >= 1.19 primary + sing-box >= 1.14 optional)
check_engine() {
  local eng="$1" min_ver="$2" raw_ver=""
  if ! command -v "$eng" >/dev/null 2>&1; then
    miss "$eng (>= $min_ver, brew install $eng)"
    if [ "$INSTALL_MODE" -eq 1 ] && command -v brew >/dev/null 2>&1; then
      echo "  -> $(tr_msg "Устанавливаю $eng через Homebrew..." "Installing $eng via Homebrew...")"
      HOMEBREW_FORBIDDEN_FORMULAE="" brew install "$eng"
      HOMEBREW_FORBIDDEN_FORMULAE="" brew pin "$eng" >/dev/null 2>&1 || true
    else
      MISSING=1
      return 0
    fi
  fi
  if [ "$eng" = "sing-box" ]; then
    raw_ver="$("$eng" version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)"
  else
    raw_ver="$("$eng" -v 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)"
  fi
  if [ -n "$raw_ver" ]; then
    if ver_ge "$raw_ver" "$min_ver"; then
      ok "$eng ($raw_ver >= $min_ver, $(command -v "$eng"))"
    else
      if [ "$INSTALL_MODE" -eq 1 ] && command -v brew >/dev/null 2>&1; then
        echo "  -> $(tr_msg "Обновляю $eng ($raw_ver < $min_ver) через Homebrew..." "Upgrading $eng ($raw_ver < $min_ver) via Homebrew...")"
        HOMEBREW_FORBIDDEN_FORMULAE="" brew unpin "$eng" >/dev/null 2>&1 || true
        HOMEBREW_FORBIDDEN_FORMULAE="" brew upgrade "$eng" || true
        HOMEBREW_FORBIDDEN_FORMULAE="" brew pin "$eng" >/dev/null 2>&1 || true
        if [ "$eng" = "sing-box" ]; then
          raw_ver="$("$eng" version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)"
        else
          raw_ver="$("$eng" -v 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n1 || true)"
        fi
      fi
      if [ -n "$raw_ver" ] && ver_ge "$raw_ver" "$min_ver"; then
        ok "$eng ($raw_ver >= $min_ver, $(command -v "$eng"))"
      else
        miss "$eng (${raw_ver:-unknown} < $min_ver — brew upgrade $eng)"
        MISSING=1
      fi
    fi
  else
    warn "$eng ($(command -v "$eng") — $(tr_msg "версия не распознана (требуется >= $min_ver)" "could not parse version (requires >= $min_ver)"))"
  fi
}

check_engine "sing-box" "1.14"
check_engine "mihomo" "1.19"

# 3. LuLu Firewall (2nd OS layer)
if [ -d "/Applications/LuLu.app" ] || [ -d "$HOME/Applications/LuLu.app" ]; then
  ok "$(tr_msg "LuLu.app установлен" "LuLu.app installed")"
else
  warn "$(tr_msg "LuLu.app не найден (рекомендуемый 2-й слой: brew install --cask lulu)" "LuLu.app not found (recommended 2nd layer: brew install --cask lulu)")"
  if [ "$INSTALL_MODE" -eq 1 ] && command -v brew >/dev/null 2>&1; then
    echo "  -> $(tr_msg "Устанавливаю LuLu через Homebrew..." "Installing LuLu via Homebrew...")"
    HOMEBREW_FORBIDDEN_CASKS="" brew install --cask lulu || true
    for _lulu_app in "/Applications/LuLu.app" "$HOME/Applications/LuLu.app"; do
      [ -d "$_lulu_app" ] && xattr -cr "$_lulu_app" 2>/dev/null || true
    done
    open -a LuLu || true
  fi
fi

# 4. System Daemons & Config State
if [ -f "/Library/LaunchDaemons/local.shytokryto.core.plist" ]; then
  if launchctl print system/local.shytokryto.core >/dev/null 2>&1 \
     && python3 -c 'import os; fd=os.open("/var/db/shytokryto/ctl/wakeup.pipe", os.O_WRONLY|os.O_NONBLOCK); os.close(fd)' 2>/dev/null; then
    ok "$(tr_msg "Системный демон ядра (local.shytokryto.core) установлен и активен" "Core daemon (local.shytokryto.core) installed and active")"
  else
    warn "$(tr_msg "Системный демон ядра (local.shytokryto.core) установлен, но не активен / wakeup.pipe недоступен (переустанови службы в shytokryto.app или sudo bash macos/daemons/install.sh)" "Core daemon (local.shytokryto.core) plist present, but service is not active or wakeup.pipe unreachable (reinstall via shytokryto.app or sudo bash macos/daemons/install.sh)")"
  fi
else
  warn "$(tr_msg "Демон ядра ещё не установлен (нажми «Установить службы» в shytokryto.app или выполни sudo bash macos/daemons/install.sh)" "Core daemon not installed yet (click Install Services in shytokryto.app or run sudo bash macos/daemons/install.sh)")"
fi

if [ -f "/Library/LaunchDaemons/local.shytokryto.killswitch.plist" ]; then
  if launchctl print system/local.shytokryto.killswitch >/dev/null 2>&1 \
     && pgrep -f shytokryto-killswitch.sh >/dev/null 2>&1; then
    ok "$(tr_msg "Kill Switch (local.shytokryto.killswitch) установлен и активен" "Kill Switch (local.shytokryto.killswitch) installed and active")"
  else
    warn "$(tr_msg "Kill Switch (local.shytokryto.killswitch) установлен, но не запущен (переустанови службы в shytokryto.app или sudo bash macos/daemons/install.sh)" "Kill Switch (local.shytokryto.killswitch) plist present, but daemon is not running (reinstall via shytokryto.app or sudo bash macos/daemons/install.sh)")"
  fi
else
  warn "$(tr_msg "Kill Switch ещё не установлен (устанавливается из shytokryto.app -> Настройки или sudo bash macos/daemons/install.sh)" "Kill Switch not installed yet (install via shytokryto.app -> Settings or sudo bash macos/daemons/install.sh)")"
fi

if [ -f "$SUPPORT/config_state.json" ]; then
  ok "$(tr_msg "Локальная конфигурация найдена" "Local configuration found")"
else
  warn "$(tr_msg "Ключи ещё не настроены — открой shytokryto.app -> VPS / Настройки или импортируй .shytokryto.json" "Keys not configured yet — open shytokryto.app -> VPS / Settings or import .shytokryto.json")"
fi

if [ "$INSTALL_MODE" -eq 1 ] && command -v mise >/dev/null 2>&1; then
  (cd "$ROOT" && mise install) || true
fi

if [ "$MISSING" -eq 0 ]; then
  echo "$(tr_msg "=== Все обязательные зависимости готовы ===" "=== All required dependencies are ready ===")"
else
  echo "$(tr_msg "=== Есть отсутствующие зависимости (запусти: bash scripts/doctor.sh --install) ===" "=== Missing dependencies detected (run: bash scripts/doctor.sh --install) ===")"
  exit 1
fi
