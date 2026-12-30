#!/bin/sh
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# One-line installer for shytokryto on macOS 15+ Universal arm64 + x86_64
# (checks Python 3.9+ via Apple CLT or Homebrew; no git, brew, mise, or full Xcode needed).
set -eu

PATH="/opt/homebrew/bin:/usr/local/bin:/Library/Frameworks/Python.framework/Versions/Current/bin:${HOME:-}/.local/bin:$PATH"
export PATH

REPO="${SHYTOKRYTO_REPO:-twelve-months/shytokryto}"
RAW_VERSION="${SHYTOKRYTO_VERSION:-}"
SKIP_CORES="${SHYTOKRYTO_SKIP_CORES:-0}"
NO_LAUNCH="${SHYTOKRYTO_NO_LAUNCH:-0}"

if [ "$(uname -s)" != "Darwin" ]; then
  printf 'Error: shytokryto runs on macOS 15+ (Sequoia / Tahoe) only.\n' >&2
  exit 1
fi

if [ -z "${HOME:-}" ]; then
  printf 'Error: HOME is unset.\n' >&2
  exit 1
fi

LANG_VAL="${SHYTOKRYTO_LANG:-$(defaults read local.shytokryto.menubar shytokryto.lang 2>/dev/null || printf 'ru')}"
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

MACOS_VER="$(sw_vers -productVersion 2>/dev/null || printf '0')"
MACOS_MAJOR="${MACOS_VER%%.*}"
case "$MACOS_MAJOR" in
  ''|*[!0-9]*) MACOS_MAJOR=0 ;;
esac
if [ "$MACOS_MAJOR" -lt 15 ]; then
  printf '%s (%s)\n' "$(tr_msg "Ошибка: shytokryto требует macOS 15+ (Sequoia / Tahoe), обнаружена" "Error: shytokryto requires macOS 15+ (Sequoia / Tahoe), found")" "$MACOS_VER" >&2
  exit 1
fi

find_real_python3() {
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

for req_cmd in curl shasum hdiutil ditto; do
  if ! command -v "$req_cmd" >/dev/null 2>&1; then
    printf '%s %s\n' "$(tr_msg "Ошибка: не найдена системная утилита" "Error: missing system tool")" "$req_cmd" >&2
    exit 1
  fi
done

PYTHON_BIN="$(find_real_python3 || true)"
if [ -z "$PYTHON_BIN" ] && command -v brew >/dev/null 2>&1; then
  printf '%s\n' "$(tr_msg "[0/5] Ставлю Python 3 через Homebrew..." "[0/5] Installing Python 3 via Homebrew...")"
  HOMEBREW_NO_AUTO_UPDATE=1 brew install python >/dev/null 2>&1 || HOMEBREW_NO_AUTO_UPDATE=1 brew install python || true
  PYTHON_BIN="$(find_real_python3 || true)"
fi
if [ -z "$PYTHON_BIN" ]; then
  xcode-select --install >/dev/null 2>&1 || true
  printf '%s\n' "$(tr_msg "Ошибка: для CLI и маршрутов требуется Python 3.9+ (в чистой macOS /usr/bin/python3 — заглушка). Нажми «Установить» в появившемся окне Apple Command Line Tools (или выполни brew install python) и повтори эту же команду." "Error: shytokryto CLI/routing needs Python 3.9+ (/usr/bin/python3 is an uninitialized macOS shim). Click Install in the Apple Command Line Tools dialog (or run brew install python) and re-run this command.")" >&2
  exit 1
fi

resolve_latest_tag() {
  rel_url="https://github.com/${REPO}/releases/latest"
  final_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$rel_url" 2>/dev/null || true)"
  resolved=""
  case "$final_url" in
    */*) resolved="${final_url##*/}" ;;
  esac
  case "$resolved" in
    v[0-9]*)
      printf '%s\n' "$resolved"
      return 0
      ;;
  esac

  api_url="https://api.github.com/repos/${REPO}/releases/latest"
  api_json="$(curl -fsSL -H 'Accept: application/vnd.github+json' "$api_url" 2>/dev/null || true)"
  resolved="$(printf '%s\n' "$api_json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  case "$resolved" in
    v[0-9]*)
      printf '%s\n' "$resolved"
      return 0
      ;;
  esac

  printf '%s %s\n' "$(tr_msg "Ошибка: не удалось определить последний релиз" "Error: failed to resolve latest release tag for")" "$REPO" >&2
  exit 1
}

if [ -n "$RAW_VERSION" ]; then
  case "$RAW_VERSION" in
    v*) TAG="$RAW_VERSION" ;;
    *) TAG="v${RAW_VERSION}" ;;
  esac
  case "$TAG" in
    v[0-9]*) ;;
    *)
      printf '%s %s\n' "$(tr_msg "Ошибка: некорректная версия SHYTOKRYTO_VERSION=" "Error: invalid SHYTOKRYTO_VERSION=")" "$RAW_VERSION" >&2
      exit 1
      ;;
  esac
else
  TAG="$(resolve_latest_tag)"
fi

DMG_URL="https://github.com/${REPO}/releases/download/${TAG}/shytokryto.dmg"
SUMS_URL="https://github.com/${REPO}/releases/download/${TAG}/SHA256SUMS"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/shytokryto-install.XXXXXX")"
chmod 700 "$TMP_DIR"
DMG_PATH="$TMP_DIR/shytokryto.dmg"
SUMS_PATH="$TMP_DIR/SHA256SUMS"
MNT_DIR="$TMP_DIR/mnt"
MOUNTED=0

cleanup() {
  if [ "$MOUNTED" -eq 1 ]; then
    hdiutil detach "$MNT_DIR" -quiet >/dev/null 2>&1 || hdiutil detach -force "$MNT_DIR" -quiet >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT INT TERM

printf '%s\n' "$(tr_msg "[1/5] Скачиваю shytokryto ${TAG} и контрольные суммы..." "[1/5] Downloading shytokryto ${TAG} and SHA256SUMS...")"
curl -fsSL "$DMG_URL" -o "$DMG_PATH"
curl -fsSL "$SUMS_URL" -o "$SUMS_PATH"

EXPECTED_SHA="$(awk '($NF == "shytokryto.dmg" || $NF == "*shytokryto.dmg") {print tolower($1); exit}' "$SUMS_PATH")"
case "$EXPECTED_SHA" in
  [0-9a-f][0-9a-f]*)
    if [ "${#EXPECTED_SHA}" -ne 64 ]; then
      printf '%s\n' "$(tr_msg "Ошибка: повреждённый формат SHA256SUMS." "Error: invalid SHA256SUMS digest format.")" >&2
      exit 1
    fi
    ;;
  *)
    printf '%s\n' "$(tr_msg "Ошибка: в SHA256SUMS не найден хэш shytokryto.dmg." "Error: shytokryto.dmg checksum not found in SHA256SUMS.")" >&2
    exit 1
    ;;
esac

ACTUAL_SHA="$(shasum -a 256 "$DMG_PATH" | awk '{print tolower($1)}')"
if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
  printf '%s\n' "$(tr_msg "Ошибка: контрольная сумма SHA-256 не совпала — установка прервана." "Error: SHA-256 verification failed — installation aborted.")" >&2
  exit 1
fi

printf '%s\n' "$(tr_msg "[2/5] Проверяю образ и устанавливаю shytokryto.app..." "[2/5] Mounting disk image and installing shytokryto.app...")"
mkdir -p "$MNT_DIR"
hdiutil attach "$DMG_PATH" -mountpoint "$MNT_DIR" -nobrowse -readonly -quiet
MOUNTED=1

if [ ! -d "$MNT_DIR/shytokryto.app" ]; then
  printf '%s\n' "$(tr_msg "Ошибка: shytokryto.app не найден внутри образа DMG." "Error: shytokryto.app not found inside DMG.")" >&2
  exit 1
fi

wait_app_exit() {
  tries="$1"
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

mkdir -p "$HOME/Applications"
if [ -w /Applications ]; then
  APP="/Applications/shytokryto.app"
else
  APP="$HOME/Applications/shytokryto.app"
fi

rm -rf "$APP"
ditto "$MNT_DIR/shytokryto.app" "$APP"
if [ "$APP" = "/Applications/shytokryto.app" ] && [ -d "$HOME/Applications/shytokryto.app" ]; then
  rm -rf "$HOME/Applications/shytokryto.app"
fi
xattr -cr "$APP" >/dev/null 2>&1 || true

hdiutil detach "$MNT_DIR" -quiet >/dev/null 2>&1 || hdiutil detach -force "$MNT_DIR" -quiet >/dev/null 2>&1 || true
MOUNTED=0

printf '%s\n' "$(tr_msg "[3/5] Настраиваю CLI (~/.local/bin/shytokryto) и локальные базы..." "[3/5] Installing CLI (~/.local/bin/shytokryto) and local rule-sets...")"
SUPPORT="$HOME/Library/Application Support/shytokryto"
mkdir -p "$SUPPORT" "$HOME/.local/bin" "$HOME/Library/LaunchAgents"
chmod 700 "$SUPPORT"

RES_DIR="$APP/Contents/Resources"
for f755 in cli.py shytokryto_mcp.py apply.py diag.py rules_sync.py subgen.py; do
  if [ -f "$RES_DIR/$f755" ]; then
    install -m 755 "$RES_DIR/$f755" "$SUPPORT/$f755"
  fi
done
for f644 in _common.py vps_ops.py 99-shytokryto.conf VERSION; do
  if [ -f "$RES_DIR/$f644" ]; then
    install -m 644 "$RES_DIR/$f644" "$SUPPORT/$f644"
  fi
done

"$PYTHON_BIN" "$SUPPORT/cli.py" diag --fix fix_cli_mcp --json >/dev/null 2>&1 || true
if [ ! -x "$HOME/.local/bin/shytokryto" ]; then
  ln -sf "$SUPPORT/cli.py" "$HOME/.local/bin/shytokryto"
fi
"$PYTHON_BIN" "$SUPPORT/rules_sync.py" --offline >/dev/null 2>&1 || true
"$PYTHON_BIN" "$SUPPORT/cli.py" migrate >/dev/null 2>&1 || true

has_core=0
for bin_name in mihomo sing-box; do
  if command -v "$bin_name" >/dev/null 2>&1 || [ -x "/opt/homebrew/bin/$bin_name" ] || [ -x "/usr/local/bin/$bin_name" ]; then
    has_core=1
    break
  fi
done

if [ "$SKIP_CORES" != "1" ] && [ "$has_core" -eq 0 ]; then
  printf '%s\n' "$(tr_msg "[4/5] Устанавливаю ядро mihomo (через Homebrew или GitHub Releases SHA-256)..." "[4/5] Installing mihomo core (Homebrew or GitHub Releases SHA-256)...")"
  "$PYTHON_BIN" "$SUPPORT/cli.py" update mihomo || true
else
  printf '%s\n' "$(tr_msg "[4/5] Ядро маршрутизации уже найдено в системе." "[4/5] Routing core already present.")"
fi

if [ "$NO_LAUNCH" != "1" ]; then
  printf '%s\n' "$(tr_msg "[5/5] Запускаю shytokryto.app..." "[5/5] Launching shytokryto.app...")"
  open "$APP"
else
  printf '%s\n' "$(tr_msg "[5/5] Установка завершена (запуск пропущен SHYTOKRYTO_NO_LAUNCH=1)." "[5/5] Installation finished (launch skipped via SHYTOKRYTO_NO_LAUNCH=1).")"
fi

printf '%s\n' "$(tr_msg "[ГОТОВО] ${APP} и CLI ~/.local/bin/shytokryto готовы к работе." "[DONE] ${APP} and ~/.local/bin/shytokryto are ready.")"
