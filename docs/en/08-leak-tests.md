# Diagnostics & External Leak Tests

Run built-in **Diagnostics** (`shytokryto diag` / `shytokryto diag --fix`) and three independent web checks after changing ISPs or installing a new browser.

## Built-in 5-Group Diagnostics

Open **Diagnostics** in `shytokryto.app` with native Peel filter tabs (**All**, **Passed**, **Issues**). Checks are organized into 5 clear groups:

1. **Mac System & Protection** — `local.shytokryto.core` and `local.shytokryto.killswitch` LaunchDaemons, all 3 Strict Lockdown `pf` states (`com.apple/shytokryto`), active `utun` tunnel, `SecretsVault` (`AES-256-GCM`) & `0700/0600` permissions, `127.0.0.1:9090` Bearer auth enforcement, Homebrew lock & `local.shytokryto.healthcheck` (`bg-check`), `sing-box check` / `mihomo -t` validation, macOS clock skew, and `LuLu Firewall`.
2. **VPS Server & Stealth** — `Vision (443/tcp)` and `XHTTP (8443/tcp)` reachability, RU DPI probe (when `RU` direction is enabled), Caddy `Self-SNI` TLS 1.3 + stripped `Server`/`Alt-Svc` headers, SSH `CPU`/`RAM`/`Disk`/daemon telemetry and pending updates, plus per-profile `sing-box.json` & `mihomo.yaml` remote health.
3. **VPN Subscriptions & Rule-Sets** — per-provider reachability, node counts, `Subscription-Userinfo` quota/expiry, and compiled `.srs` / `.mrs` / `.yaml` status (`cli/rules_sync.py`).
4. **Leak & DNS Protection** — external IPv4 vs. local ISP IP, IPv6 block, system `TUN` default route, `Fake-IP` (`198.18.0.0/15`), pinned DoH (`Control D` / `RethinkDNS`), and `localhost` dev bypass.
5. **Browsers & WebRTC** — Safari iCloud Private Relay reminder plus Chromium/Gecko privacy policies and WebRTC posture.

Every warning or error surfaces **inline 1-click fix buttons** right in its row, alongside a top-level **Fix All** action (`shytokryto diag --fix [id]` in CLI). When the tunnel is intentionally turned off (without lock) or paused for Captive Wi‑Fi, pending checks calmly show Standby.

## 1. DNS Leak Test (dnsleaktest.com)

Run **Extended Test** at [https://dnsleaktest.com](https://dnsleaktest.com) — only **Control D** or **RethinkDNS** resolvers should appear. If an ISP resolver appears, click `DNS` on the **Network** card, apply **Privacy Policies** in **Browsers**, and restart the browser (`Cmd+Q`).

## 2. IP, WebRTC & Timezone (browserleaks.com)

Check [https://browserleaks.com/](https://browserleaks.com/) (or run the built-in `127.0.0.1` **Live Privacy Test** in **Browsers**):
- **IP Address** — displays your active route IPv4 (`cli/rules_sync.py` explicitly excludes IP checkers like `ipify`, `2ip`, and `browserleaks` from `DIRECT` lists so checks are never spoofed), with IPv6 empty.
- **WebRTC** — no LAN (`192.168.x.x`, `10.x.x.x`) or ISP IP leaks.
- **JavaScript** — timezone matches your exit IP country via `Spoof Timezone` and geolocation is blocked.

## 3. Tracker Protection (coveryourtracks.eff.org)

Verify at [https://coveryourtracks.eff.org](https://coveryourtracks.eff.org) that `uBlock Origin Lite` / `uBlock Origin` / Brave Shields blocks trackers cleanly without artificial `Canvas`/`WebGL` randomization that triggers CAPTCHAs.
