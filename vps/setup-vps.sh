#!/usr/bin/env bash
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

# Universal idempotent setup script for a fresh Ubuntu 22.04+ or Debian 12+ VPS (recommended: Ubuntu 24.04 / Debian 12)
# Configures:
#   - NTP sync + journald volatile No-Logs cap (Storage=volatile, 16M / 1h) + SSH key-only hardening (when authorized_keys exist)
#   - sysctl FQ + BBR + 16MB UDP/TCP buffers + MTU probing (/etc/sysctl.d/99-shytokryto.conf)
#   - UFW firewall (rate-limited SSH, 80/tcp, 443/tcp Vision, 8443/tcp XHTTP, 443/udp Hysteria2; 3x-ui bound to 127.0.0.1)
#   - Caddy Self-SNI decoy site + mobile Remote Profile endpoint (80/tcp ACME + 127.0.0.1:9443 TLS 1.3 HTTP/2, no alt-svc/Server leak, No-Logs discard)
#   - 3x-ui + Xray 26+ with TWO VLESS Reality inbounds sharing keys:
#       * 443/tcp  -> VLESS + Reality + Vision (xtls-rprx-vision) for sing-box (Mac, iOS, Android, Apple TV) & mihomo
#       * 8443/tcp -> VLESS + Reality + XHTTP (/api/v2/stream) for mihomo split-HTTP backup
#     with RethinkDNS + Control D DoH resolvers and No-Logs defaults (loglevel: none, access/error: none)
#   - Hysteria2 QUIC/HTTP3 (443/udp) with Control D DoH, No-Logs drop-in & auto-synced ACME cert via sync-hy2-cert.{path,timer} (Let's Encrypt / ZeroSSL)
#   - shytokryto-subgen.service + shytokryto-subgen.timer (hourly auto-refresh of sing-box & Mihomo Remote Profiles; daily rules sync)
#
# Rollback:
#   systemctl disable --now shytokryto-subgen.timer sync-hy2-cert.path sync-hy2-cert.timer hysteria-server caddy x-ui || true
#   rm -f /etc/sysctl.d/99-shytokryto.conf /etc/systemd/journald.conf.d/99-shytokryto.conf && sysctl --system
#   Restore .shytokryto.bak files if present.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOMAIN=""
PANEL_PORT="33489"
VISION_PORT="443"
XHTTP_PORT="8443"
CADDY_PORT="9443"
SSH_PORT="22"
XHTTP_PATH="/api/v2/stream"
SITE_TITLE="Personal notes"

usage() {
  cat <<'EOF'
Usage: sudo bash setup-vps.sh [--domain <self-sni-domain>] [options]

Optional:
  --domain <host>       Self-SNI domain pointing (DNS Only / gray cloud) to this VPS IPv4.
                        If omitted, falls back to www.microsoft.com (Vision/XHTTP only; no Hysteria2 or HTTPS QR profile until a custom domain is set).
  --vision-port <port>  VLESS Reality Vision TCP port (default: 443)
  --xhttp-port <port>   VLESS Reality XHTTP TCP port (default: 8443)
  --caddy-port <port>   Local Caddy HTTPS loopback port (default: 9443)
  --panel-port <port>   3x-ui localhost web panel port (default: 33489, accessed via SSH tunnel)
  --ssh-port <port>     SSH port for UFW limit rule (default: 22)
  --xhttp-path <path>   VLESS XHTTP path (default: /api/v2/stream)
  --site-title <title>  Decoy landing page title (default: Personal notes)
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --domain) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; DOMAIN="$2"; shift 2 ;;
    --vision-port) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; VISION_PORT="$2"; shift 2 ;;
    --xhttp-port) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; XHTTP_PORT="$2"; shift 2 ;;
    --caddy-port) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; CADDY_PORT="$2"; shift 2 ;;
    --panel-port) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; PANEL_PORT="$2"; shift 2 ;;
    --ssh-port) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; SSH_PORT="$2"; shift 2 ;;
    --xhttp-path) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; XHTTP_PATH="$2"; shift 2 ;;
    --site-title) [ "$#" -ge 2 ] || { echo "Missing value for $1" >&2; usage >&2; exit 1; }; SITE_TITLE="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage; exit 1 ;;
  esac
done

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  echo "[ERROR] Run as root (sudo bash setup-vps.sh --domain <domain>)" >&2
  exit 1
fi

IS_FOREIGN_SNI=0
if [ -z "$DOMAIN" ] || [ "$DOMAIN" = "www.microsoft.com" ] || [ "$DOMAIN" = "microsoft.com" ]; then
  DOMAIN="www.microsoft.com"
  IS_FOREIGN_SNI=1
  echo "[INFO] No custom --domain provided -> using temporary foreign SNI (${DOMAIN})."
  echo "       Vision & XHTTP will work immediately; add your own domain later to unlock Self-SNI, Hysteria2 & HTTPS QR profiles."
fi

export DEBIAN_FRONTEND=noninteractive
APT_FLAGS=(-y -o DPkg::Lock::Timeout=120 -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold")

echo "[1/9] Preflight checks (OS, RAM/swap, port conflicts, NTP & journald cap)..."
if ! command -v apt-get >/dev/null 2>&1; then
  echo "[ERROR] Unsupported OS: Ubuntu 22.04+ or Debian 12+ (with apt-get) is required." >&2
  exit 1
fi

# Ensure at least 1 GB swap on small 512MB-1GB VPS instances to prevent OOM during install & traffic spikes
MEM_MB="$(awk '/MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 2048)"
SWAP_MB="$(awk '/SwapTotal:/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)"
if [ "$MEM_MB" -lt 1400 ] && [ "$SWAP_MB" -lt 256 ] && [ ! -f /swapfile ]; then
  echo "  Low RAM detected (${MEM_MB} MB, swap ${SWAP_MB} MB) -> creating 1 GB /swapfile..."
  if fallocate -l 1G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=1024 status=none 2>/dev/null; then
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null 2>&1 || true
    swapon /swapfile >/dev/null 2>&1 || true
    if ! grep -q '/swapfile' /etc/fstab 2>/dev/null; then
      echo '/swapfile none swap sw 0 0' >> /etc/fstab
    fi
  fi
fi

# Stop preinstalled apache2 / nginx from hosting templates if they occupy 80/tcp or 443/tcp
for web_svc in apache2 nginx httpd lighttpd; do
  if systemctl is-active --quiet "$web_svc" 2>/dev/null; then
    echo "  Stopping preinstalled $web_svc to free ports 80/443..."
    systemctl disable --now "$web_svc" >/dev/null 2>&1 || true
  fi
done

if ! command -v curl >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1 || ! command -v sqlite3 >/dev/null 2>&1 || ! command -v ufw >/dev/null 2>&1 || ! command -v openssl >/dev/null 2>&1 || ! command -v dig >/dev/null 2>&1; then
  apt-get update -o DPkg::Lock::Timeout=120 -y
  apt-get install "${APT_FLAGS[@]}" curl jq python3 sqlite3 ufw openssl ca-certificates dnsutils debian-keyring debian-archive-keyring apt-transport-https
fi

if [ "$IS_FOREIGN_SNI" -eq 0 ] && ! command -v caddy >/dev/null 2>&1; then
  apt-get update -o DPkg::Lock::Timeout=120 -y
  apt-get install "${APT_FLAGS[@]}" debian-keyring debian-archive-keyring apt-transport-https ca-certificates curl gnupg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/gpg.key' | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf 'https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt' > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -o DPkg::Lock::Timeout=120 -y
  apt-get install "${APT_FLAGS[@]}" caddy
fi

timedatectl set-ntp true >/dev/null 2>&1 || true
if command -v systemctl >/dev/null 2>&1; then
  systemctl start systemd-timesyncd >/dev/null 2>&1 || true
fi
if [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo yes)" != "yes" ] && ! systemctl is-active --quiet chrony 2>/dev/null && ! systemctl is-active --quiet systemd-timesyncd 2>/dev/null; then
  echo "[WARN] System NTP time synchronization is inactive — Reality TLS requires <30s clock skew." >&2
fi

mkdir -p /etc/systemd/journald.conf.d
cat <<'EOF' > /etc/systemd/journald.conf.d/99-shytokryto.conf
[Journal]
Storage=volatile
RuntimeMaxUse=16M
MaxRetentionSec=1h
EOF
journalctl --rotate >/dev/null 2>&1 || true
journalctl --vacuum-time=1s >/dev/null 2>&1 || true
systemctl restart systemd-journald >/dev/null 2>&1 || true

if [ -s /root/.ssh/authorized_keys ]; then
  mkdir -p /etc/ssh/sshd_config.d /run/sshd
  cat <<'EOF' > /etc/ssh/sshd_config.d/00-shytokryto.conf
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
  chmod 644 /etc/ssh/sshd_config.d/00-shytokryto.conf
  rm -f /etc/ssh/sshd_config.d/99-shytokryto.conf
  if sshd -t >/dev/null 2>&1; then
    systemctl reload ssh >/dev/null 2>&1 || systemctl reload sshd >/dev/null 2>&1 || true
  else
    echo "[WARN] sshd -t failed after writing /etc/ssh/sshd_config.d/00-shytokryto.conf; reverting." >&2
    rm -f /etc/ssh/sshd_config.d/00-shytokryto.conf
  fi
fi

echo "[2/9] Detecting VPS IPv4, ISO country code & verifying DNS..."
SERVER_IP=""
for _ip_ep in "https://api4.ipify.org" "https://ipv4.icanhazip.com" "https://checkip.amazonaws.com" "https://ifconfig.me/ip"; do
  _cand_ip="$(curl -4 -fsS --max-time 6 "$_ip_ep" 2>/dev/null | tr -d '[:space:]' || true)"
  if grep -Eq '^[0-9]+(\.[0-9]+){3}$' <<< "$_cand_ip"; then
    SERVER_IP="$_cand_ip"
    break
  fi
done
if [ -z "$SERVER_IP" ]; then
  echo "[ERROR] Failed to detect valid public IPv4 address via 4-tier lookup." >&2
  exit 1
fi
GEO_JSON="$(curl -4 -fsS --max-time 6 "https://ipwho.is/${SERVER_IP}" 2>/dev/null || echo '{}')"
VPS_COUNTRY_CODE="$(python3 -c 'import json,sys; d=json.loads(sys.argv[1]); print((d.get("country_code") or "DE").upper())' "$GEO_JSON" 2>/dev/null || echo "DE")"
RESOLVED_IP="$(dig +short A "$DOMAIN" @76.76.2.0 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+){3}$' | head -n1 || true)"
if [ -z "$RESOLVED_IP" ]; then
  RESOLVED_IP="$(dig +short A "$DOMAIN" 2>/dev/null | grep -E '^[0-9]+(\.[0-9]+){3}$' | head -n1 || true)"
fi

echo "  IPv4: $SERVER_IP | Country: $VPS_COUNTRY_CODE | SNI($DOMAIN): ${RESOLVED_IP:-unresolved}"
if [ "$IS_FOREIGN_SNI" -eq 0 ] && [ "$RESOLVED_IP" != "$SERVER_IP" ]; then
  echo "[WARN] A record for $DOMAIN (${RESOLVED_IP:-none}) != $SERVER_IP." >&2
  echo "       If using Cloudflare, set DNS Only (gray cloud) so ACME HTTP-01 and Self-SNI work." >&2
fi

RAM_MB="$(awk '/MemTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 1024)"
if [ "${RAM_MB:-1024}" -lt 900 ] 2>/dev/null; then
  SOCK_MAX_BUF="4194304"
else
  SOCK_MAX_BUF="16777216"
fi
echo "[3/9] Applying tcp_bbr + sysctl FQ + BBR + $((SOCK_MAX_BUF / 1048576))MB buffers + MTU probing..."
mkdir -p /etc/modules-load.d
printf 'tcp_bbr\n' > /etc/modules-load.d/99-shytokryto-bbr.conf
modprobe tcp_bbr >/dev/null 2>&1 || true
if [ -f /etc/sysctl.d/99-shytokryto.conf ] && [ ! -f /etc/sysctl.d/99-shytokryto.conf.shytokryto.bak ]; then
  cp -f /etc/sysctl.d/99-shytokryto.conf /etc/sysctl.d/99-shytokryto.conf.shytokryto.bak
fi
cat <<SYSCTL_EOF > /etc/sysctl.d/99-shytokryto.conf
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
net.core.rmem_max=${SOCK_MAX_BUF}
net.core.wmem_max=${SOCK_MAX_BUF}
net.ipv4.tcp_rmem=4096 87380 ${SOCK_MAX_BUF}
net.ipv4.tcp_wmem=4096 65536 ${SOCK_MAX_BUF}
net.ipv4.tcp_mtu_probing=1
net.ipv4.tcp_slow_start_after_idle=0
net.ipv4.tcp_notsent_lowat=16384
net.ipv4.tcp_fastopen=3
net.ipv4.tcp_keepalive_time=60
net.ipv4.tcp_keepalive_intvl=15
net.ipv4.tcp_keepalive_probes=5
SYSCTL_EOF
sysctl --system >/dev/null 2>&1 || echo "[WARN] Some kernel sysctls were skipped (virtualized container kernel)."

echo "[4/9] Configuring UFW firewall (3x-ui panel isolated to localhost SSH tunnel)..."
DETECTED_SSH_PORTS="$(
  python3 - "${SSH_PORT:-22}" <<'PYEOF'
import glob, os, re, subprocess, sys
ports = []
def add_p(val):
    try:
        n = int(str(val).strip())
        if 1 <= n <= 65535 and str(n) not in ports:
            ports.append(str(n))
    except Exception:
        pass
try:
    out = subprocess.check_output(["sshd", "-T"], stderr=subprocess.DEVNULL, text=True, timeout=3)
    for ln in out.splitlines():
        m = re.match(r"^port\s+(\d+)\b", ln.strip(), re.I)
        if m:
            add_p(m.group(1))
except Exception:
    pass
for path in ["/etc/ssh/sshd_config"] + sorted(glob.glob("/etc/ssh/sshd_config.d/*.conf")):
    if not os.path.isfile(path):
        continue
    try:
        for ln in open(path, encoding="utf-8", errors="ignore"):
            s = ln.split("#", 1)[0].strip()
            m = re.match(r"^Port\s+(\d+)\b", s, re.I)
            if m:
                add_p(m.group(1))
    except Exception:
        pass
add_p(sys.argv[1])
if not ports:
    ports.append("22")
print(" ".join(ports))
PYEOF
)"
FALLBACK_PORTS_ACTIVE=""
if [ -f /etc/x-ui/x-ui.db ]; then
  FALLBACK_PORTS_ACTIVE="$(sqlite3 /etc/x-ui/x-ui.db "SELECT port FROM inbounds WHERE remark='shytokryto-fallback-vision' AND enable=1;" 2>/dev/null | grep -E '^[0-9]+$' || true)"
fi
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
for sp in $DETECTED_SSH_PORTS; do
  ufw limit "${sp}/tcp" >/dev/null
done
ufw allow 80/tcp >/dev/null
ufw allow "${VISION_PORT}/tcp" >/dev/null
ufw allow "${XHTTP_PORT}/tcp" >/dev/null
ufw allow 443/udp >/dev/null
if [ -n "$FALLBACK_PORTS_ACTIVE" ]; then
  for fbp in $FALLBACK_PORTS_ACTIVE; do
    ufw allow "${fbp}/tcp" >/dev/null
  done
fi
ufw delete allow "${PANEL_PORT}/tcp" >/dev/null 2>&1 || true
ufw delete allow 2096/tcp >/dev/null 2>&1 || true
ufw --force enable >/dev/null

if [ "$IS_FOREIGN_SNI" -eq 0 ]; then
  echo "[5/9] Setting up Self-SNI decoy site & Caddy (80/tcp + 127.0.0.1:${CADDY_PORT}, h1/h2 only)..."
  mkdir -p /var/www/shytokryto /var/www/shytokryto-decoy
  for html_dst in /var/www/shytokryto/index.html /var/www/shytokryto-decoy/index.html; do
    if [ ! -f "$html_dst" ]; then
      cat <<HTML_EOF > "$html_dst"
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <title>${SITE_TITLE}</title>
  <style>body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;max-width:540px;margin:14vh auto;padding:0 24px;color:#222;line-height:1.6}h1{font-size:1.5rem;margin-bottom:.5rem}p{color:#555;margin:0}</style>
</head>
<body>
  <h1>${SITE_TITLE}</h1>
  <p>Fragments, reflections, and passing thoughts. Still taking shape.</p>
</body>
</html>
HTML_EOF
    fi
  done
  chmod 755 /var/www/shytokryto /var/www/shytokryto-decoy && chmod 644 /var/www/shytokryto/index.html /var/www/shytokryto-decoy/index.html

  if [ ! -f /etc/caddy/shytokryto-titles.caddy ]; then
    printf '# Managed by shytokryto-subgen.py\n' > /etc/caddy/shytokryto-titles.caddy
    chmod 644 /etc/caddy/shytokryto-titles.caddy
  fi
  if [ -f /etc/caddy/Caddyfile ] && [ ! -f /etc/caddy/Caddyfile.shytokryto.bak ]; then
    cp -f /etc/caddy/Caddyfile /etc/caddy/Caddyfile.shytokryto.bak
  fi
  cat <<CADDY_EOF > /etc/caddy/Caddyfile
{
	auto_https disable_redirects
	servers {
		protocols h1 h2
	}
	log {
		output discard
	}
}

http://${DOMAIN} {
	header -Server
	redir https://${DOMAIN}{uri} permanent
}

https://${DOMAIN}:${CADDY_PORT} {
	bind 127.0.0.1
	header -Server
	@sub path /sub-*/*
	header @sub Cache-Control "no-store, private"
	header @sub X-Robots-Tag "noindex, nofollow"
	header @sub profile-update-interval "3"
	header @sub profile-title "shytokryto"
	import /etc/caddy/shytokryto-titles.caddy
	@subjson path /sub-*/*.json
	@subyaml path /sub-*/*.yaml
	@sb_ios {
		path_regexp sbios ^(/sub-[A-Za-z0-9_-]+)/(?:sing-box(?:-ios)?\.json|mihomo(?:-ios)?\.yaml)$
		header_regexp User-Agent (?i)\b(?:SFI|SFT)\b
	}
	@mh_ios {
		path_regexp mhios ^(/sub-[A-Za-z0-9_-]+)/(?:mihomo(?:-ios)?\.yaml|sing-box(?:-ios)?\.json)$
		header_regexp User-Agent (?i)(?:Rabbit-?Hole/(?:iOS|iPadOS)|Rabbit-?Hole[^\r\n]*(?:iPhone|iPad|iOS|iPadOS|CFNetwork|Darwin)|Everywhere[^\r\n]*(?:iPhone|iPad|iOS)|ClashMi/[^\s]+\s+platform/ios|(?:Clash|Mihomo)[^\r\n]*(?:iPhone|iPad|platform/ios|\biOS\b))
	}
	@sb_ua_wrong {
		path_regexp sbpath ^(/sub-[A-Za-z0-9_-]+)/mihomo(?:-ios)?\.yaml$
		header_regexp User-Agent (?i)(sing-box|SFI|SFA|SFM|SFT)
	}
	@mh_ua_wrong {
		path_regexp mhpath ^(/sub-[A-Za-z0-9_-]+)/sing-box(?:-ios)?\.json$
		header_regexp User-Agent (?i)(Clash|Mihomo|Rabbit-?Hole|FlClash)
	}
	@rules path /rules/*
	header @rules Cache-Control "no-store, private"
	root * /var/www/shytokryto
	route {
		route @sb_ios {
			try_files {re.sbios.1}/sing-box-ios.json {re.sbios.1}/sing-box.json
		}
		route @mh_ios {
			try_files {re.mhios.1}/mihomo-ios.yaml {re.mhios.1}/mihomo.yaml
		}
		rewrite @sb_ua_wrong {re.sbpath.1}/sing-box.json
		rewrite @mh_ua_wrong {re.mhpath.1}/mihomo.yaml
		header @subjson Content-Type "application/json; charset=utf-8"
		header @subyaml Content-Type "text/yaml; charset=utf-8"
		file_server
	}
}
CADDY_EOF
  caddy validate --config /etc/caddy/Caddyfile >/dev/null
  mkdir -p /etc/systemd/system/caddy.service.d
  printf '[Service]\nLimitNOFILE=65536\n' > /etc/systemd/system/caddy.service.d/limits.conf
  systemctl daemon-reload
  systemctl enable caddy >/dev/null 2>&1 || true
  systemctl restart caddy
else
  echo "[5/9] Foreign SNI (${DOMAIN}) mode — disabling Caddy & skipping ACME certificate..."
  systemctl disable --now caddy >/dev/null 2>&1 || true
  mkdir -p /var/www/shytokryto
fi

echo "[6/9] Installing/configuring 3x-ui + Xray (Vision on ${VISION_PORT}/tcp + XHTTP on ${XHTTP_PORT}/tcp)..."
DB_PATH="/etc/x-ui/x-ui.db"
if [ ! -d /usr/local/x-ui ] && ! command -v x-ui >/dev/null 2>&1; then
  XUI_INST_TMP="$(mktemp /tmp/3xui-install.XXXXXX.sh)"
  curl -fsSL "https://raw.githubusercontent.com/mhsanaei/3x-ui/master/install.sh" -o "$XUI_INST_TMP"
  if [ -n "${SHYTOKRYTO_3XUI_SHA256:-}" ]; then
    echo "${SHYTOKRYTO_3XUI_SHA256}  ${XUI_INST_TMP}" | sha256sum -c -
  fi
  grep -qE '^#!/' < <(head -n1 "$XUI_INST_TMP") || { rm -f "$XUI_INST_TMP"; echo "[ERROR] Invalid 3x-ui installer script." >&2; exit 1; }
  bash "$XUI_INST_TMP" <<< $'n\n'
  rm -f "$XUI_INST_TMP"
  systemctl start x-ui >/dev/null 2>&1 || true
  for _ in $(seq 1 15); do
    if [ -f "$DB_PATH" ] && sqlite3 "$DB_PATH" "SELECT 1 FROM settings LIMIT 1" >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
fi
if [ ! -f "$DB_PATH" ] || ! sqlite3 "$DB_PATH" "SELECT 1 FROM inbounds LIMIT 1" >/dev/null 2>&1; then
  echo "[ERROR] 3x-ui installation failed or database $DB_PATH is missing." >&2
  exit 1
fi

systemctl stop x-ui >/dev/null 2>&1 || true

XRAY_BIN="$(find /usr/local/x-ui/bin -maxdepth 1 -type f -name 'xray*' -perm -111 ! -name '*.bak' ! -name '*.log' | head -n1 || true)"
if [ -z "$XRAY_BIN" ] || [ ! -x "$XRAY_BIN" ]; then
  echo "[ERROR] Xray binary not found in /usr/local/x-ui/bin" >&2
  exit 1
fi

if [ -f "$DB_PATH" ] && [ ! -f "${DB_PATH}.shytokryto.bak" ]; then
  cp -f "$DB_PATH" "${DB_PATH}.shytokryto.bak"
fi

CLIENT_META="$(python3 - "$DB_PATH" "$XRAY_BIN" "$DOMAIN" "$PANEL_PORT" "$VISION_PORT" "$XHTTP_PORT" "$CADDY_PORT" "$XHTTP_PATH" "$IS_FOREIGN_SNI" <<'PYEOF'
import json, re, secrets, sqlite3, subprocess, sys, time, uuid

db_path, xray_bin, domain, panel_port, vision_port, xhttp_port, caddy_port, xhttp_path, is_foreign_sni = sys.argv[1:10]
vision_port_i = int(vision_port)
xhttp_port_i = int(xhttp_port)
foreign_mode = (is_foreign_sni == "1")

con = sqlite3.connect(db_path)
cur = con.cursor()

def set_setting(k: str, v: str):
    cur.execute("DELETE FROM settings WHERE key = ?", (k,))
    cur.execute("INSERT INTO settings (key, value) VALUES (?, ?)", (k, v))

settings_map = {}
for k_row, v_row in cur.execute("SELECT key, value FROM settings ORDER BY id ASC").fetchall():
    if k_row not in settings_map and v_row:
        settings_map[k_row] = v_row

panel_path = (settings_map.get("webBasePath") or "").strip("/")
if not panel_path or panel_path in ("", "panel", "xui"):
    panel_path = "ui-" + secrets.token_hex(6)

for k, v in (
    ("webListen", "127.0.0.1"),
    ("webPort", str(panel_port)),
    ("webBasePath", "/" + panel_path + "/"),
    ("webCertFile", ""),
    ("webKeyFile", ""),
    ("subEnable", "false"),
    ("subListen", "127.0.0.1"),
):
    set_setting(k, v)

# Reuse existing Reality credentials from shytokryto-managed VLESS inbounds first (fallback to any enabled VLESS inbound on fresh migration)
tbl_names = {r[0] for r in cur.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall()}
rows = cur.execute(
    "SELECT id, port, settings, stream_settings FROM inbounds "
    "WHERE protocol='vless' AND remark IN ('shytokryto-vision', 'shytokryto-xhttp', 'shytokryto-fallback-vision') ORDER BY id ASC"
).fetchall()
if not rows:
    rows = cur.execute("SELECT id, port, settings, stream_settings FROM inbounds WHERE protocol='vless' ORDER BY id ASC").fetchall()
client_uuid = ""
priv = ""
pub = ""
short_id = ""
for _, _, s_raw, st_raw in rows:
    try:
        sj = json.loads(s_raw or "{}")
        st = json.loads(st_raw or "{}")
        clients = sj.get("clients") or []
        if not client_uuid and clients and clients[0].get("id"):
            client_uuid = str(clients[0]["id"]).strip()
        rs = st.get("realitySettings") or {}
        if not priv and rs.get("privateKey"):
            priv = str(rs["privateKey"]).strip()
        if not pub and (rs.get("settings") or {}).get("publicKey"):
            pub = str(rs["settings"]["publicKey"]).strip()
        sids = rs.get("shortIds") or []
        if not short_id and sids and str(sids[0]).strip():
            short_id = str(sids[0]).strip()
    except Exception:
        continue

if not client_uuid and "clients" in tbl_names:
    try:
        c_row = cur.execute("SELECT uuid FROM clients WHERE enable=1 AND uuid IS NOT NULL AND uuid != '' ORDER BY id ASC LIMIT 1").fetchone()
        if c_row and c_row[0]:
            client_uuid = str(c_row[0]).strip()
    except Exception:
        pass

if not client_uuid:
    client_uuid = str(uuid.uuid4())
if not short_id:
    short_id = secrets.token_hex(4)

if not priv or not pub:
    out = subprocess.check_output([xray_bin, "x25519"], text=True)
    m_priv = re.search(r"Private\s*key:\s*(\S+)", out, re.I)
    m_pub = re.search(r"(?:Public\s*key|Password):\s*(\S+)", out, re.I)
    priv = m_priv.group(1).strip() if m_priv else priv
    pub = m_pub.group(1).strip() if m_pub else pub

def reality_block():
    return {
        "show": False,
        "xver": 0,
        "dest": f"{domain}:443" if foreign_mode else f"127.0.0.1:{caddy_port}",
        "serverNames": [domain],
        "privateKey": priv,
        "minClientVer": "0.0.0",
        "maxClientVer": "",
        "maxTimediff": 0,
        "shortIds": [short_id],
        "settings": {
            "publicKey": pub,
            "fingerprint": "chrome",
            "serverName": "",
            "spiderX": "/",
        },
    }

sniff_obj = {"enabled": True, "destOverride": ["http", "tls", "quic", "fakedns"], "routeOnly": True}

def upsert_inbound(port_num: int, remark: str, tag: str, email: str, flow: str, network: str):
    s_obj = {
        "clients": [{"id": client_uuid, "flow": flow, "email": email, "enable": True}],
        "decryption": "none",
        "fallbacks": [],
    }
    st_obj = {
        "network": network,
        "security": "reality",
        "externalProxy": [],
        "realitySettings": reality_block(),
        "sockopt": {"tcpKeepAliveIdle": 60, "tcpKeepAliveInterval": 15, "tcpNoDelay": True},
    }
    if network == "xhttp":
        st_obj["xhttpSettings"] = {"path": xhttp_path, "mode": "auto"}
    else:
        st_obj["tcpSettings"] = {"acceptProxyProtocol": False, "header": {"type": "none"}}

    inbound_cols = [r[1] for r in cur.execute("PRAGMA table_info(inbounds)").fetchall()]
    existing = cur.execute("SELECT id FROM inbounds WHERE port=? LIMIT 1", (port_num,)).fetchone()
    if existing:
        if "allocate" in inbound_cols:
            cur.execute(
                "UPDATE inbounds SET remark=?, enable=1, listen='', protocol='vless', settings=?, stream_settings=?, tag=?, sniffing=?, allocate=? WHERE id=?",
                (remark, json.dumps(s_obj), json.dumps(st_obj), tag, json.dumps(sniff_obj), '{"strategy":"always","refresh":5,"concurrency":3}', existing[0]),
            )
        else:
            cur.execute(
                "UPDATE inbounds SET remark=?, enable=1, listen='', protocol='vless', settings=?, stream_settings=?, tag=?, sniffing=? WHERE id=?",
                (remark, json.dumps(s_obj), json.dumps(st_obj), tag, json.dumps(sniff_obj), existing[0]),
            )
    else:
        row_vals = {
            "user_id": 1,
            "up": 0,
            "down": 0,
            "total": 0,
            "remark": remark,
            "enable": 1,
            "expiry_time": 0,
            "listen": "",
            "port": port_num,
            "protocol": "vless",
            "settings": json.dumps(s_obj),
            "stream_settings": json.dumps(st_obj),
            "tag": tag,
            "sniffing": json.dumps(sniff_obj),
            "allocate": '{"strategy":"always","refresh":5,"concurrency":3}',
        }
        ins_cols = [c for c in inbound_cols if c != "id" and c in row_vals]
        cur.execute(
            f"INSERT INTO inbounds ({', '.join(ins_cols)}) VALUES ({', '.join('?' for _ in ins_cols)})",
            tuple(row_vals[c] for c in ins_cols),
        )

upsert_inbound(vision_port_i, "shytokryto-vision", f"inbound-{vision_port_i}", "shytokryto-vision", "xtls-rprx-vision", "tcp")
upsert_inbound(xhttp_port_i, "shytokryto-xhttp", f"inbound-{xhttp_port_i}", "shytokryto-xhttp", "", "xhttp")

# Synchronize normalized clients & client_inbounds tables on 3x-ui 3.12+ (per-inbound flow_override)
if "clients" in tbl_names and "client_inbounds" in tbl_names:
    now_ms = int(time.time() * 1000)
    cl_cols = [r[1] for r in cur.execute("PRAGMA table_info(clients)").fetchall()]
    cl_row = cur.execute("SELECT id, email FROM clients WHERE uuid=? ORDER BY id ASC LIMIT 1", (client_uuid,)).fetchone()
    if cl_row is None:
        cl_row = cur.execute("SELECT id, email FROM clients ORDER BY id ASC LIMIT 1").fetchone()
    if cl_row is not None:
        cid, c_email = int(cl_row[0]), str(cl_row[1] or "shytokryto-vision")
        upd_sets = ["uuid=?", "flow=''", "enable=1"]
        upd_vals = [client_uuid]
        if "updated_at" in cl_cols:
            upd_sets.append("updated_at=?")
            upd_vals.append(now_ms)
        upd_vals.append(cid)
        cur.execute(f"UPDATE clients SET {', '.join(upd_sets)} WHERE id=?", tuple(upd_vals))
    else:
        c_email = "shytokryto-vision"
        new_cl = {
            "email": c_email,
            "sub_id": secrets.token_hex(8),
            "uuid": client_uuid,
            "flow": "",
            "enable": 1,
            "total_gb": 0,
            "expiry_time": 0,
            "limit_ip": 0,
            "created_at": now_ms,
            "updated_at": now_ms,
            "snapshot_revision": "",
        }
        ins_cols = [c for c in cl_cols if c != "id" and c in new_cl]
        cur.execute(
            f"INSERT INTO clients ({', '.join(ins_cols)}) VALUES ({', '.join('?' for _ in ins_cols)})",
            tuple(new_cl[c] for c in ins_cols),
        )
        cid = int(cur.lastrowid)

    cur.execute("DELETE FROM client_inbounds WHERE inbound_id NOT IN (SELECT id FROM inbounds)")
    for ib_id, ib_st_raw in cur.execute(
        "SELECT id, stream_settings FROM inbounds "
        "WHERE protocol='vless' AND enable=1 AND remark IN ('shytokryto-vision', 'shytokryto-xhttp', 'shytokryto-fallback-vision') "
        "ORDER BY id ASC"
    ).fetchall():
        try:
            ib_net = str((json.loads(ib_st_raw or "{}")).get("network") or "tcp").lower()
        except Exception:
            ib_net = "tcp"
        ib_flow = "" if ib_net in ("xhttp", "splithttp", "ws", "grpc", "httpupgrade") else "xtls-rprx-vision"
        cur.execute(
            "INSERT OR REPLACE INTO client_inbounds (client_id, inbound_id, flow_override, created_at) VALUES (?, ?, ?, ?)",
            (cid, int(ib_id), ib_flow, now_ms),
        )

    if "client_traffics" in tbl_names:
        ct_row = cur.execute("SELECT id FROM client_traffics WHERE email=? LIMIT 1", (c_email,)).fetchone()
        if ct_row is None:
            v_ib = cur.execute("SELECT id FROM inbounds WHERE port=? AND protocol='vless' LIMIT 1", (vision_port_i,)).fetchone()
            v_ib_id = int(v_ib[0]) if v_ib else 1
            cur.execute(
                "INSERT INTO client_traffics (inbound_id, enable, email, up, down, expiry_time, total) VALUES (?, 1, ?, 0, 0, 0, 0)",
                (v_ib_id, c_email),
            )

# Always ensure Xray template config has safe DoH resolvers and zero logging (No-Logs default)
default_tpl = {
    "log": {"loglevel": "none", "access": "none", "error": "none", "dnsLog": False},
    "api": {"tag": "api", "services": ["HandlerService", "LoggerService", "StatsService"]},
    "inbounds": [
        {
            "tag": "api",
            "listen": "127.0.0.1",
            "port": 62789,
            "protocol": "dokodemo-door",
            "settings": {"address": "127.0.0.1"},
        }
    ],
    "outbounds": [
        {
            "tag": "direct",
            "protocol": "freedom",
            "settings": {"domainStrategy": "ForceIPv4"},
            "streamSettings": {"sockopt": {"tcpKeepAliveIdle": 60, "tcpKeepAliveInterval": 15, "tcpNoDelay": True}},
        },
        {"tag": "blocked", "protocol": "blackhole", "settings": {}},
    ],
    "policy": {
        "system": {"statsInboundDownlink": True, "statsInboundUplink": True},
        "levels": {"0": {"connIdle": 600, "statsUserDownlink": True, "statsUserUplink": True}},
    },
    "routing": {
        "domainStrategy": "AsIs",
        "rules": [
            {"type": "field", "inboundTag": ["api"], "outboundTag": "api"},
            {"type": "field", "ip": ["geoip:private"], "outboundTag": "blocked"},
            {"type": "field", "protocol": ["bittorrent"], "outboundTag": "blocked"},
        ],
    },
    "stats": {},
}

tpl_row = cur.execute("SELECT value FROM settings WHERE key='xrayTemplateConfig'").fetchone()
tpl = None
if tpl_row and tpl_row[0]:
    try:
        tpl = json.loads(tpl_row[0])
    except Exception:
        tpl = None
if not isinstance(tpl, dict):
    tpl = default_tpl

tpl["log"] = {"loglevel": "none", "access": "none", "error": "none", "dnsLog": False}
if not isinstance(tpl.get("policy"), dict):
    tpl["policy"] = default_tpl["policy"]
if not isinstance(tpl["policy"].get("levels"), dict):
    tpl["policy"]["levels"] = {}
lvl0 = tpl["policy"]["levels"].get("0")
if not isinstance(lvl0, dict):
    lvl0 = {}
lvl0["connIdle"] = 600
tpl["policy"]["levels"]["0"] = lvl0
if isinstance(tpl.get("outbounds"), list):
    for ob in tpl["outbounds"]:
        if isinstance(ob, dict) and ob.get("protocol") == "freedom":
            ob.setdefault("settings", {})["domainStrategy"] = "ForceIPv4"
            st_ob = ob.get("streamSettings") if isinstance(ob.get("streamSettings"), dict) else {}
            sk_ob = st_ob.get("sockopt") if isinstance(st_ob.get("sockopt"), dict) else {}
            sk_ob.update({"tcpKeepAliveIdle": 60, "tcpKeepAliveInterval": 15, "tcpNoDelay": True})
            st_ob["sockopt"] = sk_ob
            ob["streamSettings"] = st_ob
tpl["dns"] = {
    "hosts": {
        "sky.rethinkdns.com": "172.67.70.254",
        "p0.freedns.controld.com": "76.76.2.11",
    },
    "servers": [
        {
            "address": "https+local://p0.freedns.controld.com/p0",
            "domains": [
                "domain:instagram.com",
                "domain:instagr.am",
                "domain:ig.me",
                "domain:cdninstagram.com",
                "domain:fbcdn.net",
                "domain:facebook.com",
                "domain:facebook.net",
                "domain:fb.com",
                "domain:fb.me",
                "domain:fb.watch",
                "domain:fb.gg",
                "domain:fbsbx.com",
                "domain:m.me",
                "domain:threads.net",
                "domain:threads.com",
                "domain:messenger.com",
                "domain:meta.com",
            ],
        },
        "https+local://sky.rethinkdns.com/dns-query",
        "https+local://p0.freedns.controld.com/p0",
    ],
    "queryStrategy": "UseIPv4",
}
set_setting("xrayTemplateConfig", json.dumps(tpl))

con.commit()
con.close()
print(json.dumps({
    "uuid": client_uuid,
    "publicKey": pub,
    "shortId": short_id,
    "panel3xuiPath": panel_path,
}))
PYEOF
)"

chmod 600 "$DB_PATH"
PANEL_CREDS_JSON="$(python3 - <<'PYEOF'
import json, pathlib, secrets

exp_p = pathlib.Path("/root/shytokryto-server-export.json")
u, p = "", ""
if exp_p.exists():
    try:
        d = json.loads(exp_p.read_text(encoding="utf-8"))
        u = str(d.get("panel3xuiUsername") or "").strip()
        p = str(d.get("panel3xuiPassword") or "")
    except Exception:
        pass
if not u:
    u = "adm-" + secrets.token_hex(4)
if not p.strip():
    p = secrets.token_hex(12)
print(json.dumps({"username": u, "password": p}))
PYEOF
)"
PANEL_USER="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["username"])' "$PANEL_CREDS_JSON")"
PANEL_PASS="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["password"])' "$PANEL_CREDS_JSON")"
if [ -x /usr/local/x-ui/x-ui ]; then
  /usr/local/x-ui/x-ui setting -username "$PANEL_USER" -password "$PANEL_PASS" >/dev/null 2>&1 || true
fi
mkdir -p /etc/systemd/system/x-ui.service.d
printf '[Service]\nLimitNOFILE=524288\n' > /etc/systemd/system/x-ui.service.d/limits.conf
systemctl daemon-reload
systemctl enable --now x-ui
systemctl restart x-ui
# Post-install UFW cleanup in case 3x-ui installer opened panel ports
ufw delete allow "${PANEL_PORT}/tcp" >/dev/null 2>&1 || true
ufw delete allow 2096/tcp >/dev/null 2>&1 || true
ufw delete allow 2053/tcp >/dev/null 2>&1 || true
ufw reload >/dev/null 2>&1 || true

HY2_PASSWORD=""
if [ "$IS_FOREIGN_SNI" -eq 0 ]; then
  echo "[7/9] Waiting for Caddy ACME TLS cert & configuring Hysteria2 (443/udp)..."
  if ! command -v hysteria >/dev/null 2>&1; then
    HY2_INST_TMP="$(mktemp /tmp/hy2-install.XXXXXX.sh)"
    curl -fsSL "https://get.hy2.sh/" -o "$HY2_INST_TMP"
    if [ -n "${SHYTOKRYTO_HY2_SHA256:-}" ]; then
      echo "${SHYTOKRYTO_HY2_SHA256}  ${HY2_INST_TMP}" | sha256sum -c -
    fi
    grep -qE '^#!/' < <(head -n1 "$HY2_INST_TMP") || { rm -f "$HY2_INST_TMP"; echo "[ERROR] Invalid Hysteria2 installer script." >&2; exit 1; }
    bash "$HY2_INST_TMP"
    rm -f "$HY2_INST_TMP"
  fi

  CADDY_CERT_ROOT="/var/lib/caddy/.local/share/caddy/certificates"
  CRT_FOUND=""
  for _ in $(seq 1 15); do
    CRT_FOUND="$(find "$CADDY_CERT_ROOT" -type f -name "${DOMAIN}.crt" 2>/dev/null | head -n1 || true)"
    if [ -n "$CRT_FOUND" ]; then
      break
    fi
    sleep 2
  done

  mkdir -p /etc/hysteria/certs
  if [ -f /etc/hysteria/config.yaml ] && grep -qE '^[[:space:]]*password:' /etc/hysteria/config.yaml; then
    HY2_PASSWORD="$(awk -F: '/^[[:space:]]*password:/{gsub(/["'\''[:space:]]/,"",$2); print $2; exit}' /etc/hysteria/config.yaml)"
  fi
  [ -n "$HY2_PASSWORD" ] || HY2_PASSWORD="$(openssl rand -hex 18)"

  if [ -f /etc/hysteria/config.yaml ] && [ ! -f /etc/hysteria/config.yaml.shytokryto.bak ]; then
    cp -f /etc/hysteria/config.yaml /etc/hysteria/config.yaml.shytokryto.bak
  fi
  cat <<HY2_EOF > /etc/hysteria/config.yaml
listen: :443

quic:
  maxIdleTimeout: 60s

udpIdleTimeout: 5m

tls:
  cert: /etc/hysteria/certs/${DOMAIN}.crt
  key: /etc/hysteria/certs/${DOMAIN}.key
  alpn:
    - h3

auth:
  type: password
  password: ${HY2_PASSWORD}

masquerade:
  type: file
  file:
    dir: /var/www/shytokryto-decoy

resolver:
  type: https
  https:
    addr: 76.76.2.11:443
    sni: p0.freedns.controld.com
    timeout: 10s

outbounds:
  - name: direct_v4
    type: direct
    direct:
      mode: 4

acl:
  inline:
    - reject(10.0.0.0/8)
    - reject(172.16.0.0/12)
    - reject(192.168.0.0/16)
    - reject(100.64.0.0/10)
    - reject(127.0.0.0/8)
    - reject(0.0.0.0/8)
    - reject(169.254.0.0/16)
    - reject(224.0.0.0/4)
    - reject(fc00::/7)
    - reject(fe80::/10)
    - reject(::1/128)
    - direct_v4(all)
HY2_EOF
  if getent group hysteria >/dev/null 2>&1; then
    chown root:hysteria /etc/hysteria/config.yaml
    chmod 640 /etc/hysteria/config.yaml
  else
    chown root:root /etc/hysteria/config.yaml
    chmod 600 /etc/hysteria/config.yaml
  fi

  cat <<SYNC_EOF > /usr/local/bin/sync-hy2-cert.sh
#!/usr/bin/env bash
set -euo pipefail
DST="/etc/hysteria/certs"
mkdir -p "\$DST"
CRT_FILE=""
KEY_FILE=""
for CADDY_CERT_ROOT in "/var/lib/caddy/.local/share/caddy/certificates" "/root/.local/share/caddy/certificates"; do
  [ -d "\$CADDY_CERT_ROOT" ] || continue
  CRT_FILE="\$(find "\$CADDY_CERT_ROOT" -type f -name "${DOMAIN}.crt" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2- || true)"
  if [ -n "\$CRT_FILE" ] && [ -f "\$CRT_FILE" ]; then
    CAND_KEY="\${CRT_FILE%.crt}.key"
    if [ -f "\$CAND_KEY" ]; then
      KEY_FILE="\$CAND_KEY"
    else
      KEY_FILE="\$(find "\$(dirname "\$CRT_FILE")" -maxdepth 1 -type f -name "*.key" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -n1 | cut -d' ' -f2- || true)"
    fi
    if [ -n "\$KEY_FILE" ] && [ -f "\$KEY_FILE" ]; then
      break
    fi
  fi
done
if [ -n "\$CRT_FILE" ] && [ -n "\$KEY_FILE" ] && [ -f "\$CRT_FILE" ] && [ -f "\$KEY_FILE" ]; then
  CHANGED=0
  if ! cmp -s "\$CRT_FILE" "\$DST/${DOMAIN}.crt" 2>/dev/null || ! cmp -s "\$KEY_FILE" "\$DST/${DOMAIN}.key" 2>/dev/null; then
    CHANGED=1
  fi
  if [ "\$CHANGED" = "1" ]; then
    install -m 644 -o root -g root "\$CRT_FILE" "\$DST/${DOMAIN}.crt"
    if getent group hysteria >/dev/null 2>&1; then
      install -m 640 -o root -g hysteria "\$KEY_FILE" "\$DST/${DOMAIN}.key"
    else
      install -m 600 -o root -g root "\$KEY_FILE" "\$DST/${DOMAIN}.key"
    fi
    systemctl restart hysteria-server || true
  elif ! systemctl is-active --quiet hysteria-server 2>/dev/null; then
    systemctl start hysteria-server || true
  fi
fi
SYNC_EOF
  chmod 755 /usr/local/bin/sync-hy2-cert.sh

  cat <<PATH_EOF > /etc/systemd/system/sync-hy2-cert.path
[Unit]
Description=Watch Caddy ACME cert for ${DOMAIN} and sync to Hysteria2

[Path]
PathChanged=/var/lib/caddy/.local/share/caddy/certificates
PathChanged=/var/lib/caddy/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${DOMAIN}
PathChanged=/var/lib/caddy/.local/share/caddy/certificates/acme.zerossl.com-v2-dv90/${DOMAIN}
PathChanged=/root/.local/share/caddy/certificates
PathChanged=/root/.local/share/caddy/certificates/acme-v02.api.letsencrypt.org-directory/${DOMAIN}
PathChanged=/root/.local/share/caddy/certificates/acme.zerossl.com-v2-dv90/${DOMAIN}
PATH_EOF
  if [ -n "${CRT_FOUND:-}" ]; then
    printf 'PathChanged=%s\n' "$CRT_FOUND" >> /etc/systemd/system/sync-hy2-cert.path
  fi
  cat <<'PATH_TAIL' >> /etc/systemd/system/sync-hy2-cert.path

[Install]
WantedBy=multi-user.target
PATH_TAIL

  cat <<'SVC_EOF' > /etc/systemd/system/sync-hy2-cert.service
[Unit]
Description=Sync Caddy TLS certificate to Hysteria2

[Service]
Type=oneshot
ExecStart=/usr/local/bin/sync-hy2-cert.sh
SVC_EOF

  cat <<'SYNTMR_EOF' > /etc/systemd/system/sync-hy2-cert.timer
[Unit]
Description=Periodic fallback check for Caddy ACME cert sync to Hysteria2

[Timer]
OnBootSec=2min
OnUnitActiveSec=10min
Persistent=true

[Install]
WantedBy=timers.target
SYNTMR_EOF

  mkdir -p /etc/systemd/system/hysteria-server.service.d
  cat <<'HYLOG_EOF' > /etc/systemd/system/hysteria-server.service.d/nologs.conf
[Service]
StandardOutput=null
StandardError=null
LimitNOFILE=524288
HYLOG_EOF

  systemctl daemon-reload
  systemctl enable sync-hy2-cert.path >/dev/null 2>&1 || true
  systemctl restart sync-hy2-cert.path
  systemctl enable sync-hy2-cert.timer >/dev/null 2>&1 || true
  systemctl restart sync-hy2-cert.timer
  /usr/local/bin/sync-hy2-cert.sh || true
  systemctl enable hysteria-server >/dev/null 2>&1 || true
  if [ -s "/etc/hysteria/certs/${DOMAIN}.crt" ] && [ -s "/etc/hysteria/certs/${DOMAIN}.key" ]; then
    systemctl restart hysteria-server || true
  else
    echo "[WARN] ACME cert for ${DOMAIN} not ready yet — sync-hy2-cert.{path,timer} will start hysteria-server once ACME succeeds." >&2
  fi
else
  echo "[7/9] Foreign SNI (${DOMAIN}) mode — disabling Hysteria2 until a custom domain is configured..."
  systemctl disable --now hysteria-server sync-hy2-cert.path sync-hy2-cert.timer >/dev/null 2>&1 || true
fi

echo "[8/9] Configuring shytokryto-subgen (auto-updating sing-box Remote Profile)..."
mkdir -p /etc/shytokryto/profiles /root/shytokryto-backups
chmod 700 /etc/shytokryto /etc/shytokryto/profiles /root/shytokryto-backups

if [ -f "${SCRIPT_DIR}/shytokryto-subgen.py" ]; then
  install -m 755 -o root -g root "${SCRIPT_DIR}/shytokryto-subgen.py" /usr/local/bin/shytokryto-subgen.py
fi
RULES_SYNC_SRC=""
if [ -f "${SCRIPT_DIR}/rules_sync.py" ]; then
  RULES_SYNC_SRC="${SCRIPT_DIR}/rules_sync.py"
elif [ -f "${SCRIPT_DIR}/../cli/rules_sync.py" ]; then
  RULES_SYNC_SRC="${SCRIPT_DIR}/../cli/rules_sync.py"
fi
if [ -n "$RULES_SYNC_SRC" ]; then
  install -m 755 -o root -g root "$RULES_SYNC_SRC" /usr/local/bin/shytokryto-rules-sync.py
  /usr/bin/python3 /usr/local/bin/shytokryto-rules-sync.py --out-dir /var/www/shytokryto/rules --status /etc/shytokryto/rules_status.json --public || true
fi

REMOTE_SUB_URL="$(python3 - "$CLIENT_META" "$SERVER_IP" "$DOMAIN" "$VPS_COUNTRY_CODE" "$VISION_PORT" "$XHTTP_PORT" "$XHTTP_PATH" "$HY2_PASSWORD" "$IS_FOREIGN_SNI" <<'PYEOF'
import glob, json, pathlib, secrets, sys

meta = json.loads(sys.argv[1])
server_ip, domain, cc, vision_port, xhttp_port, xhttp_path, hy2_pass, is_foreign_sni = sys.argv[2:10]
subgen_path = pathlib.Path("/etc/shytokryto/subgen.json")

existing = {}
if subgen_path.exists():
    try:
        existing = json.loads(subgen_path.read_text(encoding="utf-8"))
    except Exception:
        existing = {}

sub_token = str(existing.get("subToken") or "").strip()
if not sub_token or len(sub_token) < 32:
    sub_token = secrets.token_hex(32)

out_rel = f"sub-{sub_token}/sing-box.json"
out_abs = f"/var/www/shytokryto/{out_rel}"
out_mh_abs = f"/var/www/shytokryto/sub-{sub_token}/mihomo.yaml"

shared_vps = {
    "serverIp": server_ip,
    "visionPort": vision_port,
    "xhttpPort": xhttp_port,
    "serverName": domain,
    "vpsCountryCode": cc,
    "xhttpPath": xhttp_path,
    "fingerprint": "chrome",
    "uuid": meta["uuid"],
    "publicKey": meta["publicKey"],
    "shortId": meta["shortId"],
    "hy2Password": hy2_pass,
}
if is_foreign_sni == "1":
    shared_vps["selfSniEnabled"] = False
    shared_vps["foreignSniDomain"] = domain
else:
    shared_vps["selfSniEnabled"] = True
    shared_vps["savedCustomSniDomain"] = domain

subgen_cfg = {
    **existing,
    "subToken": sub_token,
    "outputPath": out_abs,
    "outputMihomoPath": out_mh_abs,
    "mobile": True,
    **shared_vps,
}
if "routingMode" not in subgen_cfg:
    subgen_cfg["routingMode"] = "dual" if subgen_cfg.get("vpnSubUrl") else "vps_only"

subgen_path.write_text(json.dumps(subgen_cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
subgen_path.chmod(0o600)

for pf_str in sorted(glob.glob("/etc/shytokryto/profiles/*.json")):
    pf_p = pathlib.Path(pf_str)
    try:
        pf_cfg = json.loads(pf_p.read_text(encoding="utf-8"))
    except Exception:
        continue
    if not isinstance(pf_cfg, dict) or str(pf_cfg.get("routingMode") or "").strip() == "vpn_only":
        continue
    pf_cfg.update(shared_vps)
    tmp_p = pf_p.with_suffix(".json.tmp")
    tmp_p.write_text(json.dumps(pf_cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    tmp_p.chmod(0o600)
    tmp_p.replace(pf_p)

print("" if is_foreign_sni == "1" else f"https://{domain}/{out_rel}")
PYEOF
)"

cat <<'HOURLY_EOF' > /usr/local/bin/shytokryto-subgen-hourly.sh
#!/usr/bin/env bash
exec 9>/run/shytokryto-subgen.lock
flock -w 120 9 || exit 0
FAILED=0
NEED_RULES=0
if [ ! -f /etc/shytokryto/rules_status.json ] || [ ! -f /var/www/shytokryto/rules/ru-blocked.yaml ] || [ ! -f /var/www/shytokryto/rules/ru-blocked-ip.srs ] || [ ! -f /var/www/shytokryto/rules/ru-blocked-ip.mrs ] || [ ! -f /var/www/shytokryto/rules/category-ru.mrs ] || [ ! -f /var/www/shytokryto/rules/geoip-ru.srs ] || [ ! -f /var/www/shytokryto/rules/geoip-ru.mrs ]; then
  NEED_RULES=1
else
  NOW_TS=$(date +%s)
  RS_TS=$(stat -c %Y /etc/shytokryto/rules_status.json 2>/dev/null || echo 0)
  if [ $((NOW_TS - RS_TS)) -ge 72000 ]; then
    NEED_RULES=1
  fi
fi
if [ "$NEED_RULES" = "1" ] && [ -x /usr/local/bin/shytokryto-rules-sync.py ]; then
  /usr/bin/python3 /usr/local/bin/shytokryto-rules-sync.py --out-dir /var/www/shytokryto/rules --status /etc/shytokryto/rules_status.json --public || FAILED=1
fi
link_rules_dirs() {
  shopt -s nullglob
  for d in /var/www/shytokryto/sub-*; do
    if [ -d "$d" ]; then
      mkdir -p "$d/rules"
      for rf in "$d/rules"/*.srs "$d/rules"/*.mrs "$d/rules"/*.yaml; do
        [ -e "$rf" ] || continue
        [ -e "/var/www/shytokryto/rules/$(basename "$rf")" ] || rm -f "$rf"
      done
      local files=(/var/www/shytokryto/rules/*.srs /var/www/shytokryto/rules/*.mrs /var/www/shytokryto/rules/*.yaml)
      [ "${#files[@]}" -gt 0 ] && ln -f "${files[@]}" "$d/rules/" 2>/dev/null || true
    fi
  done
  shopt -u nullglob
}
link_rules_dirs
if [ -x /usr/local/bin/shytokryto-subgen.py ]; then
  if [ -f /etc/shytokryto/subgen.json ]; then
    /usr/bin/python3 /usr/local/bin/shytokryto-subgen.py --config /etc/shytokryto/subgen.json --reuse-recent-cache 180 --mobile || FAILED=1
  fi
  for f in /etc/shytokryto/profiles/*.json; do
    if [ -f "$f" ]; then
      /usr/bin/python3 /usr/local/bin/shytokryto-subgen.py --config "$f" --cache /etc/shytokryto/provider_cache.json --reuse-recent-cache 180 --mobile || FAILED=1
    fi
  done
fi
link_rules_dirs
exit "$FAILED"
HOURLY_EOF
chmod 755 /usr/local/bin/shytokryto-subgen-hourly.sh

cat <<'SUBSVC_EOF' > /etc/systemd/system/shytokryto-subgen.service
[Unit]
Description=Generate shytokryto sing-box & Mihomo Remote Profiles
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
TimeoutStartSec=300
ExecStart=/usr/local/bin/shytokryto-subgen-hourly.sh
SUBSVC_EOF

cat <<'SUBTMR_EOF' > /etc/systemd/system/shytokryto-subgen.timer
[Unit]
Description=Hourly refresh of shytokryto sing-box & Mihomo Remote Profiles

[Timer]
OnCalendar=hourly
RandomizedDelaySec=5m
Persistent=true

[Install]
WantedBy=timers.target
SUBTMR_EOF

systemctl daemon-reload
if [ -x /usr/local/bin/shytokryto-rules-sync.py ] && [ ! -s /etc/shytokryto/rules_status.json ]; then
  /usr/bin/python3 /usr/local/bin/shytokryto-rules-sync.py --out-dir /var/www/shytokryto/rules --status /etc/shytokryto/rules_status.json --offline --public || true
fi
if [ -x /usr/local/bin/shytokryto-subgen.py ]; then
  /usr/local/bin/shytokryto-subgen-hourly.sh || true
  systemctl enable --now shytokryto-subgen.timer
fi

echo "[9/9] Saving metadata export file (/root/shytokryto-server-export.json, chmod 600)..."
python3 - "$CLIENT_META" "$SERVER_IP" "$DOMAIN" "$VPS_COUNTRY_CODE" "$VISION_PORT" "$XHTTP_PORT" "$PANEL_PORT" "$XHTTP_PATH" "$HY2_PASSWORD" "$REMOTE_SUB_URL" "$PANEL_USER" "$PANEL_PASS" <<'PYEOF'
import json, pathlib, sys
meta = json.loads(sys.argv[1])
server_ip, domain, cc, vision_port, xhttp_port, panel_port, xhttp_path, hy2_pass, remote_url, panel_user, panel_pass = sys.argv[2:13]
out = {
    "serverIp": server_ip,
    "serverPort": vision_port,
    "visionPort": vision_port,
    "xhttpPort": xhttp_port,
    "panelPort": panel_port,
    "serverName": domain,
    "vpsCountryCode": cc,
    "transport": "tcp",
    "xhttpPath": xhttp_path,
    "fingerprint": "chrome",
    "uuid": meta["uuid"],
    "publicKey": meta["publicKey"],
    "shortId": meta["shortId"],
    "hy2Password": hy2_pass,
    "panel3xuiPath": meta["panel3xuiPath"],
    "panel3xuiUsername": panel_user,
    "panel3xuiPassword": panel_pass,
    "remoteSingBoxUrl": remote_url,
}
p = pathlib.Path("/root/shytokryto-server-export.json")
p.write_text(json.dumps(out, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
p.chmod(0o600)
PYEOF

echo ""
echo "[DONE] VPS configured for ${DOMAIN} (${SERVER_IP}, ${VPS_COUNTRY_CODE})."
echo "       Open shytokryto.app -> VPS -> Pull Keys from VPS (SSH) to import keys without exposing secrets."
