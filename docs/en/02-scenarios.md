# Scenarios, Profiles & Clean Setup on Another Mac

Switch profiles and routes anytime from the `shytokryto.app` sidebar, the Menu Bar icon, or the unified CLI (`shytokryto profile ...`).

## Multi-Profile Workflows (Schema v2)

Keep tailored configurations side by side without re-editing rules manually:

- **`Main`** — daily `VPN Auto → VPS` chain with enabled regional directions (`RU`/`BY`/`AZ`) and `Forbid DIRECT` active.
- **`Travel`** — mobile or hotel Wi‑Fi profile favoring `VPS (Hysteria2)` when carriers throttle TCP, plus selected subscriptions.
- **`Family` (`vpn_only`)** — subscription-only profile that completely strips your personal VPS IP and credentials from exported mobile QR profiles.

Key profile features:
- **Zero-disruption editing:** select any profile in the sidebar to customize rules, toggle directions, or export QR profiles in **Client Setup** while your Mac stays connected on `activeProfileId`.
- **Selective section import:** in **Parameters**, copy only the sections you want from another profile (directions & `Forbid DIRECT`, default routes, games, custom rules, failover/LAN).
- **Profile deletion & token revocation:** deleting a profile immediately removes its `/var/www/shytokryto/sub-<token>` directory on your VPS over SSH.

## Recommended Presets by Location

| Location | Core Categories | Notes |
| --- | --- | --- |
| Outside RU/BY/AZ & VPS Country | `🌍 World`: `VPN Auto → VPS`, Directions: `VPN RU Auto`/`BY Auto`/`AZ Auto`, VPS Country: `VPS` | Everyday anti-fraud mode with `Forbid DIRECT` enabled |
| Inside RU, BY, or AZ *(trusted local ISP)* | `🌍 World`: `VPN Auto → VPS`, Local Direction: `DIRECT` *(requires unlocking `Forbid DIRECT`)*, Foreign VPS: `VPS` | Local banking opens directly while AI/work SaaS always see your static VPS IP |
| Inside Your VPS Country *(e.g. `DE`)* | `🌍 World`: `VPN Auto → VPS`, Other Directions: `VPN RU Auto`/`BY Auto`, `DE`: `DIRECT` or `VPS` | Domestic portals open with lowest latency |
| Travel / Congested Wi‑Fi or LTE | `🌍 World`: `VPS (Hysteria2)` or `VPS`, `🎮 Games`: `VPN Games Auto` (or `VPN Games`) | Fast UDP/QUIC bypasses TCP throttling without transit overhead |
| Torrents / Android TV `TorrServe` | `🧲 Torrents`: `VPN Torrents Auto` / `VPN Torrents` (when P2P nodes exist) or `REJECT` / deliberate `DIRECT` | P2P nodes stay isolated from all other groups and never leak onto regular VPN or personal VPS; pin a specific P2P location in `VPN Torrents` |

- Run **Diagnostics** (`shytokryto diag`) while traveling to verify `Vision` (`443/tcp`), `XHTTP` (`8443/tcp`), and `Hysteria2` (`443/udp`).
- On hotel or airport Captive Wi‑Fi portals, trigger **Pause 5m** (`shytokryto captive on`) from the Menu Bar or **Settings** — the tunnel and Kill Switch pause for 5 minutes and flush the Fake-IP cache, then re-arm automatically.

## Clean Installation on Another Mac

Neither the repository nor `shytokryto.dmg` contains personal secrets or server addresses:

### Option 1: One-Line Installer, `.dmg`, or Homebrew Cask

1. Run `curl -fsSL https://raw.githubusercontent.com/twelve-months/shytokryto/main/install.sh | sh` (checks macOS 15+ and working Python 3.9+, downloads Universal `arm64 + x86_64` `.dmg`, verifies `SHA256SUMS`, clears quarantine, and installs the CLI wrapper & `mihomo`), or download `shytokryto.dmg` manually / install via `brew install --cask shytokryto`. Missing `mihomo`, `sing-box`, or `LuLu` install in 1 click directly in the Welcome wizard or **Settings → Component Updates**.
2. On the Welcome screen:
   - click **Restore from Backup** to import `.shytokryto.json` (plain or password-encrypted `AES-256-GCM`), or
   - paste your VPN subscription URL(s) and optionally connect your VPS over SSH.
3. Install background daemons once in **Settings** (Touch ID prompt) so everyday VPN switching is passwordless.

### Option 2: Build from Source (`bash` or `mise`)

Xcode Command Line Tools (`xcode-select --install`) and working Python `3.9+` suffice (`mise run bootstrap` works as an optional shortcut):

```bash
git clone https://github.com/twelve-months/shytokryto.git ~/shytokryto
cd ~/shytokryto
./scripts/install.sh --with-deps
```

When provisioning a fresh VPS (Ubuntu 22.04+ or Debian 12+; Ubuntu 24.04 / Debian 12 recommended), copy your SSH key first if needed (`ssh-copy-id -i ~/.ssh/id_ed25519.pub -o IdentityAgent=none -o IdentitiesOnly=yes root@203.0.113.10`), point an `A` record (such as `edge.example.com`) in Cloudflare with **DNS Only (grey cloud)** enabled, upload the 5 required scripts, run `setup-vps.sh`, and link it on Mac:

```bash
# On Mac — upload the 5 provisioning scripts (RFC 5737 documentation IP example):
scp vps/setup-vps.sh vps/shytokryto-subgen.py vps/vps_ops.py cli/_common.py cli/rules_sync.py root@203.0.113.10:/root/

# On the VPS:
sudo bash /root/setup-vps.sh --domain edge.example.com

# On Mac:
shytokryto vps set root@203.0.113.10
```

## Automatic SSH Alias (`~/.ssh/config`)

When connecting or syncing a VPS (`shytokryto.app` or `shytokryto vps set`), `shytokryto` backs up `~/.ssh/config.shytokryto.bak` and idempotently writes a clean alias such as `vps-de`. Check status anytime with `shytokryto vps status` or re-sync keys with `shytokryto vps sync`.

> **Avoid double tunneling:** If your home router runs a network-wide VPN, assign your Mac, iPhone, and Android MAC addresses to the router's **Direct (No VPN)** policy so their native `shytokryto` / `sing-box` tunnels operate at full MTU.
